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
import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../config/heading_calibration_store.dart';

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
  double _pitchDeg = 0, _rollDeg = 0; // device-orientation diagnostics (deg)
  String _orientationMode = 'flat'; // 'flat' | 'upright' (which axis is forward)
  double _fieldMagnitude = 0;
  DateTime? _lastGoodSampleAt; // last in-range magnetometer sample
  DateTime? _lastLogAt; // throttle for the debug log

  // MAP-NORTH calibration — a GLOBAL property of the building/map, so it is
  // SHARED across every CompassService instance. Test 10 calibrates it once and
  // live navigation + Test 11/12 all use the same value IMMEDIATELY (each
  // instance keeps its own sensor stream, but reads this shared calibration).
  // mapHeading = normalize(sign * magnetic − offset); `sign` is −1 when the
  // device compass runs backwards. null offset = uncalibrated.
  static double? _mapNorthOffsetDeg;
  static double _headingSign = 1.0;

  // Default MAP-NORTH offset for THIS building, used until Test-10 calibration
  // sets one. After the tilt fix the SENSOR heading is true magnetic heading
  // (0 = magnetic north); the floor-plan image's "up" is ~90° CLOCKWISE of
  // magnetic north, so mapHeading = magnetic − 90. Derived from on-device
  // readings: magnetic 85°→up, 186°→right, 351°→left ⇒ offset ≈ 90° (≤~9°
  // residual = magnetometer noise). A saved/Test-10 offset OVERRIDES this;
  // clearMapNorth() falls back to it. Proven in test/compass_heading_test.dart.
  static const double _defaultMapNorthOffsetDeg = 90.0;

  // Simple additive fine-tune offset applied ON TOP of the map heading, set by
  // the one-tap "align to the corridor I'm standing in" calibration:
  //   correctedHeadingDeg = normalize(mapHeadingDeg + _headingOffsetDeg).
  // Shared (static) like the map-north calibration; persisted across launches.
  static double _headingOffsetDeg = 0.0;

  // Test 13 per-direction calibration TABLE: (target map angle → measured
  // magnetic). When present (≥2 points) it takes precedence and corrects the
  // heading. Shared (static) like the offset.
  //
  // The phone compass is almost always LINEAR — possibly mirrored (turning CW
  // decreases the magnetic reading) and globally rotated, but a straight line:
  //   mapHeading = normalize(sign * magnetic − offset).
  // So we fit that 2-parameter line ROBUSTLY through every captured point
  // (averaging out per-direction noise) instead of interpolating point-to-point.
  // Piecewise interpolation overfits a single bad capture and throws its two
  // neighbouring directions far off — the classic "East is way wrong" symptom.
  // Only when the best-fit residual is large (a genuinely NON-linear compass)
  // do we fall back to piecewise [_interpTable].
  static List<({double target, double measured})>? _calTable;

  // Cached robust fit of [_calTable] to mapHeading = normalize(sign*mag − off).
  // Recomputed only when the table is (re)assigned via [_assignTable].
  static ({double sign, double offset, double rms, int dropped})? _tableFit;

  // Above this best-fit residual (deg) the compass is treated as genuinely
  // NON-linear and we fall back to piecewise table interpolation; at or below
  // it the robust linear fit (which ignores per-capture noise) is used.
  static const double _maxLinearFitRmsDeg = 18.0;

  // A momentary out-of-range field (passing a steel door, a speaker) should NOT
  // drop the heading fix — we keep using the last good smoothed heading for a
  // short grace period instead of freezing the marker.
  static const Duration _fixGrace = Duration(seconds: 3);

  bool get running => _running;

  /// True while we have a usable smoothed heading whose last in-range sample is
  /// recent (survives brief magnetic interference).
  bool get hasFix {
    if (_smoothedHeadingDeg == null || _lastGoodSampleAt == null) return false;
    return DateTime.now().difference(_lastGoodSampleAt!) < _fixGrace;
  }

  // ── Raw magnetic heading (0 = magnetic north, clockwise) ──
  double get headingDeg => _smoothedHeadingDeg ?? 0.0;
  double get headingRad => (_smoothedHeadingDeg ?? 0.0) * pi / 180.0;
  double get tiltDeg => _tiltAngleDeg;
  double get pitchDeg => _pitchDeg;
  double get rollDeg => _rollDeg;
  String get orientationMode => _orientationMode;
  double get fieldUt => _fieldMagnitude;

  // ── Map-aligned heading (0 = image-up, clockwise) ──
  // If calibrated, subtract the map-north offset; otherwise fall back to the
  // raw magnetic heading so relative turns still register (only the absolute
  // alignment to the map is off until the user locks it in Test 10).
  bool get headingCalibrated =>
      (_calTable != null && _calTable!.length >= 2) || _mapNorthOffsetDeg != null;
  bool get usingTable => _calTable != null && _calTable!.length >= 2;

  /// True when the table is corrected by the robust LINEAR fit (the common
  /// mirrored-but-linear compass). False ⇒ piecewise interpolation fallback
  /// (genuinely non-linear compass) or no table at all.
  bool get usingLinearFit =>
      _calTable != null &&
      _calTable!.length < 6 &&
      _tableFit != null &&
      _tableFit!.rms <= _maxLinearFitRmsDeg;
  double? get headingFitSign => _tableFit?.sign;
  double? get headingFitOffsetDeg => _tableFit?.offset;
  double? get headingFitRmsDeg => _tableFit?.rms;
  int get headingFitDropped => _tableFit?.dropped ?? 0;

  /// One-line human summary of the active calibration (for diagnostics).
  String get calibrationSummary {
    final f = _tableFit;
    if (_calTable != null && f != null) {
      final hand = f.sign < 0 ? 'mirrored' : 'normal';
      final mode = (f.rms <= _maxLinearFitRmsDeg && _calTable!.length < 6)
          ? 'linear-fit'
          : 'piecewise';
      final drop = f.dropped > 0 ? ', dropped ${f.dropped} outlier' : '';
      return '$mode · $hand · offset ${f.offset.toStringAsFixed(0)}° · '
          'residual ${f.rms.toStringAsFixed(1)}°$drop · ${_calTable!.length} pts';
    }
    if (_mapNorthOffsetDeg != null) {
      return 'offset ${_mapNorthOffsetDeg!.toStringAsFixed(0)}° · '
          '${_headingSign < 0 ? "mirrored" : "normal"}';
    }
    return 'uncalibrated (raw magnetic)';
  }

  double? get mapNorthOffsetDeg => _mapNorthOffsetDeg;
  double get headingSign => _headingSign;
  bool get mirrored => _headingSign < 0;

  double get mapHeadingDeg {
    final h = _smoothedHeadingDeg ?? 0.0;
    // Test-13 table wins when present.
    final table = _calTable;
    if (table != null && table.length >= 2) {
      final fit = _tableFit;
      // Use the robust LINEAR fit only for a SPARSE table or a near-linear
      // compass. With a FULL per-direction table (≥6 dirs) trust it POINT-BY-
      // POINT (piecewise): a soft-iron-distorted / non-linear compass (45° turns
      // producing 8°…83° changes) cannot be corrected by ANY single line.
      if (fit != null && fit.rms <= _maxLinearFitRmsDeg && table.length < 6) {
        return normalizeDeg(fit.sign * h - fit.offset);
      }
      return _interpTable(h, table);
    }
    final off = _mapNorthOffsetDeg ?? _defaultMapNorthOffsetDeg;
    return normalizeDeg(_headingSign * h - off);
  }

  /// Fine-tune offset (deg) added on top of [mapHeadingDeg] by the "align to
  /// corridor" calibration.
  double get headingOffsetDeg => _headingOffsetDeg;

  /// FINAL heading used for the ARROW and PDR MOVEMENT: the map heading plus the
  /// fine-tune offset (0 = image-up, clockwise).
  double get correctedHeadingDeg =>
      normalizeDeg(mapHeadingDeg + _headingOffsetDeg);

  /// Normalises any angle (deg) into [0, 360). Dart's `%` is already
  /// non-negative for a positive divisor, but the double `+360` wrap keeps it
  /// correct for every input and is the single place heading is normalised.
  static double normalizeDeg(double deg) => (deg % 360 + 360) % 360;

  // Piecewise circular interpolation of the per-direction table: maps a raw
  // magnetic heading to the corrected map heading. Robust to handedness +
  // non-linear distortion because it interpolates between MEASURED magnetics.
  static double _interpTable(
      double h, List<({double target, double measured})> table) {
    final pts = [...table]..sort((a, b) => a.measured.compareTo(b.measured));
    final n = pts.length;
    for (var i = 0; i < n; i++) {
      final a = pts[i], b = pts[(i + 1) % n];
      var span = b.measured - a.measured;
      if (span <= 0) span += 360; // circular forward span (last→first wraps)
      var rel = (h - a.measured) % 360;
      if (rel < 0) rel += 360;
      if (rel <= span || i == n - 1) {
        var dT = b.target - a.target;
        dT = (dT + 540) % 360 - 180; // shortest circular path for the target
        final f = span > 1e-6 ? (rel / span).clamp(0.0, 1.0) : 0.0;
        return ((a.target + dT * f) % 360 + 360) % 360;
      }
    }
    return h;
  }

  /// Pure test/diagnostic hook: the corrected map heading for a raw magnetic
  /// heading given a Test-13 calibration table (same math as [mapHeadingDeg]).
  static double headingFromTable(
          double rawMagnetic, List<({double target, double measured})> table) =>
      _correctWithTable(rawMagnetic, table);

  /// Corrects [h] using [table]: a robust linear fit when the compass is linear
  /// (the usual case), else piecewise interpolation. Same decision the live
  /// [mapHeadingDeg] makes — kept here so tests exercise the real path.
  static double _correctWithTable(
      double h, List<({double target, double measured})> table) {
    final fit = _fitLinear(table);
    // Full per-direction table (≥6 dirs) → piecewise (see mapHeadingDeg).
    if (fit != null && fit.rms <= _maxLinearFitRmsDeg && table.length < 6) {
      return normalizeDeg(fit.sign * h - fit.offset);
    }
    return _interpTable(h, table);
  }

  /// Robust circular-linear fit of the calibration [table] to the model
  ///   mapHeading = normalize(sign * magnetic − offset).
  /// Auto-selects handedness ([sign] ±1) and rejects a SINGLE outlier capture
  /// (a steel cabinet nearby, a mis-aimed direction) which would otherwise drag
  /// the offset and corrupt that whole region. Returns null for < 2 points;
  /// [rms] is the residual (deg) after rejection, [dropped] the outliers cut.
  static ({double sign, double offset, double rms, int dropped})? _fitLinear(
      List<({double target, double measured})> table) {
    if (table.length < 2) return null;
    final base = _fitFixed(table);
    if (table.length >= 4) {
      var worstIdx = -1;
      var worst = 0.0, second = 0.0;
      for (var i = 0; i < table.length; i++) {
        final e = _signedFitErr(base.sign, base.offset, table[i]).abs();
        if (e > worst) {
          second = worst;
          worst = e;
          worstIdx = i;
        } else if (e > second) {
          second = e;
        }
      }
      // Drop one point only if it is both large AND clearly worse than the rest
      // (so true non-linear distortion, where many points are off, is NOT cut —
      // that case keeps a high residual and falls back to piecewise).
      if (worst > 20 && worst > 2.5 * (second + 1)) {
        final kept = [
          for (var i = 0; i < table.length; i++)
            if (i != worstIdx) table[i]
        ];
        final refit = _fitFixed(kept);
        return (
          sign: refit.sign,
          offset: refit.offset,
          rms: refit.rms,
          dropped: 1
        );
      }
    }
    return (sign: base.sign, offset: base.offset, rms: base.rms, dropped: 0);
  }

  // Best (sign, offset) for a fixed point set. For each handedness the offset is
  // the CIRCULAR MEAN of (sign*measured − target); the sign with the smaller
  // residual wins. Circular mean keeps wrap-around (359°/1°) correct.
  static ({double sign, double offset, double rms}) _fitFixed(
      List<({double target, double measured})> pts) {
    ({double sign, double offset, double rms})? best;
    for (final sign in const [1.0, -1.0]) {
      var s = 0.0, c = 0.0;
      for (final p in pts) {
        final off = (sign * p.measured - p.target) * pi / 180.0;
        s += sin(off);
        c += cos(off);
      }
      final offset = normalizeDeg(atan2(s, c) * 180.0 / pi);
      var sumSq = 0.0;
      for (final p in pts) {
        final e = _signedFitErr(sign, offset, p);
        sumSq += e * e;
      }
      final rms = sqrt(sumSq / pts.length);
      if (best == null || rms < best.rms) {
        best = (sign: sign, offset: offset, rms: rms);
      }
    }
    return best!;
  }

  // Signed shortest-path error (deg, −180..180) of the fit at one point.
  static double _signedFitErr(
      double sign, double offset, ({double target, double measured}) p) {
    final pred = normalizeDeg(sign * p.measured - offset);
    return (pred - p.target + 540) % 360 - 180;
  }

  /// Loads the persisted calibration (call once at startup / before live).
  Future<void> loadPersistedOffset() async {
    _assignTable(await HeadingCalibrationStore.loadTable());
    final cal = await HeadingCalibrationStore.load();
    if (cal != null) {
      _mapNorthOffsetDeg = cal.offsetDeg;
      _headingSign = cal.sign;
    }
    _headingOffsetDeg = await HeadingCalibrationStore.loadHeadingOffset();
  }

  /// Sets the Test-13 per-direction calibration table (target → measured).
  Future<void> setCalibrationTable(
      List<({double target, double measured})> table,
      {bool persist = true}) async {
    _assignTable(table);
    if (persist && _calTable != null) {
      await HeadingCalibrationStore.saveTable(_calTable!);
    }
  }

  // Single place the calibration table is (re)assigned: stores it and refreshes
  // the cached robust linear fit so every reader sees a consistent pair.
  static void _assignTable(List<({double target, double measured})>? table) {
    _calTable = (table != null && table.length >= 2) ? table : null;
    _tableFit = _calTable != null ? _fitLinear(_calTable!) : null;
  }

  /// Sets the full calibration (sign + offset), optionally persisting it.
  Future<void> setCalibration(double sign, double offsetDeg,
      {bool persist = true}) async {
    _headingSign = sign >= 0 ? 1.0 : -1.0;
    _mapNorthOffsetDeg = normalizeDeg(offsetDeg);
    if (persist) {
      await HeadingCalibrationStore.save(_mapNorthOffsetDeg!, _headingSign);
    }
  }

  /// Sets only the offset, keeping the current sign (used by the route-bearing
  /// auto-calibration fallback).
  Future<void> setMapNorthOffset(double offsetDeg, {bool persist = true}) async {
    await setCalibration(_headingSign, offsetDeg, persist: persist);
  }

  /// Nudges the offset by [deltaDeg] (fine manual tuning), persisting it.
  Future<void> nudgeMapNorthOffset(double deltaDeg) async {
    await setCalibration(_headingSign, (_mapNorthOffsetDeg ?? 0.0) + deltaDeg);
  }

  /// Sets the fine-tune offset so the CORRECTED heading equals [targetDeg] right
  /// now — [targetDeg] is the bearing of the corridor the user is facing. This
  /// is the "align to corridor" calibration. Persisted.
  Future<void> calibrateOffsetForTarget(double targetDeg) async {
    _headingOffsetDeg = normalizeDeg(targetDeg - mapHeadingDeg);
    await HeadingCalibrationStore.saveHeadingOffset(_headingOffsetDeg);
  }

  /// Clears just the fine-tune heading offset (keeps the map-north calibration).
  Future<void> clearHeadingOffset() async {
    _headingOffsetDeg = 0.0;
    await HeadingCalibrationStore.saveHeadingOffset(0.0);
  }

  /// Clears ALL calibration (offset/sign + Test-13 table + fine-tune offset).
  Future<void> clearMapNorth() async {
    _mapNorthOffsetDeg = null;
    _headingSign = 1.0;
    _headingOffsetDeg = 0.0;
    _assignTable(null);
    await HeadingCalibrationStore.clear();
  }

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
    _lastGoodSampleAt = null;
  }

  /// Pure, TESTABLE heading from accelerometer (gravity) + magnetometer using
  /// the full rotation matrix — the Android getRotationMatrix → getOrientation
  /// algorithm. The azimuth is TILT-INVARIANT (pitch/roll never flip it), and
  /// the "forward" axis is remapped from device +Y (phone flat) to device −Z
  /// (phone upright/back-camera) so the heading is the real walking direction in
  /// BOTH holds. Result: 0 = magnetic north, CLOCKWISE (90 E, 180 S, 270 W).
  /// Heading is NaN for a degenerate sample (freefall / on the magnetic pole).
  /// Every sign is proven in test/compass_heading_test.dart — no +180/flip hacks.
  @visibleForTesting
  static ({double heading, double pitchDeg, double rollDeg, String mode})
      computeHeadingFromSensors(
          double ax, double ay, double az, double mx, double my, double mz) {
    // H = M × A  → points East (horizontal, ⟂ to gravity & field)
    var hx = my * az - mz * ay;
    var hy = mz * ax - mx * az;
    var hz = mx * ay - my * ax;
    final normH = sqrt(hx * hx + hy * hy + hz * hz);
    final normA = sqrt(ax * ax + ay * ay + az * az);
    if (normH < 1e-6 || normA < 1e-6) {
      return (heading: double.nan, pitchDeg: 0, rollDeg: 0, mode: 'invalid');
    }
    hx /= normH;
    hy /= normH;
    hz /= normH;
    final aix = ax / normA, aiy = ay / normA, aiz = az / normA; // gravity (Up)
    // N = A × H → points North (horizontal). Rows [H, N, A] = device→world matrix.
    // azimuth needs only N's North-component (R[4]) and Up-component (R[5]).
    final ny = aiz * hx - aix * hz;
    final nz = aix * hy - aiy * hx;
    // Pitch/roll (getOrientation) for diagnostics + orientation detection.
    final pitch = asin((-aiy).clamp(-1.0, 1.0));
    final roll = atan2(-aix, aiz);
    // Remap the "forward" axis: device +Y when the phone is more FLAT, device −Z
    // when more UPRIGHT — i.e. whichever of the two is more horizontal. They
    // agree at ~45°, so the switch is seamless (no jump). This is the coordinate
    // remap that keeps the heading consistent flat↔upright.
    final useFlat = aiy.abs() < aiz.abs();
    final headingRad = useFlat ? atan2(hy, ny) : atan2(-hz, -nz);
    var heading = headingRad * 180.0 / pi;
    if (heading < 0) heading += 360;
    return (
      heading: heading,
      pitchDeg: pitch * 180.0 / pi,
      rollDeg: roll * 180.0 / pi,
      mode: useFlat ? 'flat' : 'upright',
    );
  }

  void _update() {
    _fieldMagnitude = sqrt(_mX * _mX + _mY * _mY + _mZ * _mZ);
    if (_fieldMagnitude < _minFieldUt || _fieldMagnitude > _maxFieldUt) {
      return; // magnetic interference / no signal → don't pollute the heading
    }

    final gravNorm = sqrt(_aX * _aX + _aY * _aY + _aZ * _aZ);
    if (gravNorm < 0.1) return;

    final gzN = _aZ / gravNorm;
    _tiltAngleDeg = acos(gzN.clamp(-1.0, 1.0)) * 180.0 / pi;

    // ── Heading via the FULL rotation matrix (getRotationMatrix→getOrientation),
    // tilt-invariant + axis-remapped for upright hold. No +180/sign hacks; the
    // signs are proven in test/compass_heading_test.dart. ──
    final hd = computeHeadingFromSensors(_aX, _aY, _aZ, _mX, _mY, _mZ);
    if (hd.heading.isNaN) return; // degenerate sample (freefall / magnetic pole)
    _pitchDeg = hd.pitchDeg;
    _rollDeg = hd.rollDeg;
    _orientationMode = hd.mode;
    final heading = hd.heading;

    if (kDebugMode) {
      final now = DateTime.now();
      if (_lastLogAt == null ||
          now.difference(_lastLogAt!) > const Duration(milliseconds: 500)) {
        _lastLogAt = now;
        debugPrint('[Compass] rawHeading=${heading.toStringAsFixed(1)}° '
            'pitch=${hd.pitchDeg.toStringAsFixed(0)}° '
            'roll=${hd.rollDeg.toStringAsFixed(0)}° mode=${hd.mode} '
            'tilt=${_tiltAngleDeg.toStringAsFixed(0)}° '
            'field=${_fieldMagnitude.toStringAsFixed(0)}µT → '
            'map=${mapHeadingDeg.toStringAsFixed(1)}° '
            'corrected/arrow=${correctedHeadingDeg.toStringAsFixed(1)}°');
      }
    }

    // Circular EMA smoothing.
    if (_smoothedHeadingDeg == null) {
      _smoothedHeadingDeg = heading;
    } else {
      final delta = _angleDiff(heading, _smoothedHeadingDeg!);
      _smoothedHeadingDeg =
          (_smoothedHeadingDeg! + delta * _smoothingAlpha + 360) % 360;
    }
    _lastGoodSampleAt = DateTime.now();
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
