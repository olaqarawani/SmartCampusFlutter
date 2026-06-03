// services/compass_service.dart
//
// Tilt-compensated magnetic compass for heading-aware PDR.
//
// The math here is copied verbatim from the Test 9 (PDR Heading) diagnostic
// screen, which produced a RELIABLE reading (σ ≈ 0.1°) on the target device.
// It fuses the magnetometer (heading) with the accelerometer (gravity/tilt)
// so the heading stays correct even when the phone is not perfectly flat.
//
// Usage:
//   final compass = CompassService();
//   compass.start();
//   ... compass.headingRad / compass.headingDeg / compass.hasFix ...
//   compass.stop();

import 'dart:async';
import 'dart:math';
import 'package:sensors_plus/sensors_plus.dart';

class CompassService {
  // Earth's field is ~25–65 µT. Outside [20,100] => interference, ignore sample.
  static const double _minFieldUt = 20.0;
  static const double _maxFieldUt = 100.0;
  static const double _smoothingAlpha = 0.15;

  StreamSubscription? _magSub;
  StreamSubscription? _accSub;
  bool _running = false;

  double _mX = 0, _mY = 0, _mZ = 0;
  double _aX = 0, _aY = 0, _aZ = 9.81;

  double? _smoothedHeadingDeg; // null until first valid sample
  double _tiltAngleDeg = 0;
  double _fieldMagnitude = 0;

  bool get running => _running;

  /// True once we have a usable, in-range heading fix.
  bool get hasFix =>
      _smoothedHeadingDeg != null &&
      _fieldMagnitude >= _minFieldUt &&
      _fieldMagnitude <= _maxFieldUt;

  double get headingDeg => _smoothedHeadingDeg ?? 0.0;
  double get headingRad => (_smoothedHeadingDeg ?? 0.0) * pi / 180.0;
  double get tiltDeg => _tiltAngleDeg;
  double get fieldUt => _fieldMagnitude;

  void start() {
    if (_running) return;
    _running = true;
    _smoothedHeadingDeg = null;
    _accSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      _aX = e.x;
      _aY = e.y;
      _aZ = e.z;
    });
    _magSub = magnetometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      _mX = e.x;
      _mY = e.y;
      _mZ = e.z;
      _update();
    });
  }

  void stop() {
    _running = false;
    _magSub?.cancel();
    _accSub?.cancel();
    _magSub = null;
    _accSub = null;
    _smoothedHeadingDeg = null;
  }

  void _update() {
    _fieldMagnitude = sqrt(_mX * _mX + _mY * _mY + _mZ * _mZ);
    if (_fieldMagnitude < _minFieldUt || _fieldMagnitude > _maxFieldUt) {
      return; // magnetic interference / no signal → don't pollute the heading
    }

    final gravNorm = sqrt(_aX * _aX + _aY * _aY + _aZ * _aZ);
    if (gravNorm < 0.1) return;

    final gxN = _aX / gravNorm;
    final gyN = _aY / gravNorm;
    final gzN = _aZ / gravNorm;

    _tiltAngleDeg = acos(gzN.clamp(-1.0, 1.0)) * 180.0 / pi;

    // Tilt-compensated heading (identical to Test 9).
    final pitch = atan2(gxN, sqrt(gyN * gyN + gzN * gzN));
    final roll = atan2(-gyN, gzN);

    final xH = _mX * cos(pitch) + _mZ * sin(pitch);
    final yH = _mX * sin(roll) * sin(pitch) +
        _mY * cos(roll) -
        _mZ * sin(roll) * cos(pitch);

    var heading = atan2(-yH, xH) * 180.0 / pi;
    if (heading < 0) heading += 360;

    // Circular EMA smoothing.
    if (_smoothedHeadingDeg == null) {
      _smoothedHeadingDeg = heading;
    } else {
      final delta = _angleDiff(heading, _smoothedHeadingDeg!);
      _smoothedHeadingDeg =
          (_smoothedHeadingDeg! + delta * _smoothingAlpha + 360) % 360;
    }
  }

  // Signed smallest angular difference, in degrees (-180 .. +180).
  double _angleDiff(double a, double b) {
    double d = a - b;
    while (d > 180) {
      d -= 360;
    }
    while (d < -180) {
      d += 360;
    }
    return d;
  }
}
