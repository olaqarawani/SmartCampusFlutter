// screens/diagnostics/test_9_pdr_heading.dart
//
// اختبار #9: PDR Heading & Direction Diagnostic
//
// المشكلة اللي نشخصها:
//   - الـ PdrService الحالي "أعمى" عن الاتجاه — يعد خطوات فقط
//   - يتحرك على المسار المحسوب بناءً على عدد الخطوات (scalar distance فقط)
//   - لا يستخدم magnetometer ولا gyroscope
//   - إذا المستخدم مشى بعكس الاتجاه أو في ممر جانبي، السستم ما يعرف
//
// هذا الـ test يعرض:
//   1. Compass Heading من الـ magnetometer (تعويض التمايل)
//   2. حالة الـ magnetometer: RELIABLE / UNRELIABLE / NO_SIGNAL
//   3. Phone orientation: هل الهاتف عمودي؟ مائل؟ أفقي؟
//   4. Gyroscope: سرعة الدوران
//   5. تشخيص: هل يمكن استخدام الاتجاه لتحسين PDR؟

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

class Test9PdrHeadingScreen extends StatefulWidget {
  const Test9PdrHeadingScreen({super.key});

  @override
  State<Test9PdrHeadingScreen> createState() =>
      _Test9PdrHeadingScreenState();
}

class _Test9PdrHeadingScreenState extends State<Test9PdrHeadingScreen> {
  StreamSubscription<MagnetometerEvent>? _magSub;
  StreamSubscription<AccelerometerEvent>? _accelSub;
  StreamSubscription<GyroscopeEvent>? _gyroSub;

  // Raw sensor values
  double _mX = 0, _mY = 0, _mZ = 0;
  double _aX = 0, _aY = 0, _aZ = 9.81;
  double _gX = 0, _gY = 0, _gZ = 0;

  // Computed values
  double _headingDeg = 0; // tilt-compensated compass heading (0-360)
  double _magneticFieldStrength = 0; // µT — should be 25-65 for Earth
  double _tiltAngleDeg = 0; // phone tilt from vertical
  double _gyroDps = 0; // gyroscope magnitude in degrees/second

  // Heading history for stability detection
  final List<double> _headingHistory = [];
  double _headingStdDev = 0;

  // Running averages (smoothing)
  double _smoothedHeading = 0;
  bool _hasSmoothed = false;

  // Track sensor availability
  bool _magAvailable = true;
  bool _gyroAvailable = true;

  // Heading lock: user can "lock" current heading as reference
  double? _referenceHeading;
  double _headingDelta = 0;

  @override
  void initState() {
    super.initState();
    _startSensors();
  }

  @override
  void dispose() {
    _magSub?.cancel();
    _accelSub?.cancel();
    _gyroSub?.cancel();
    super.dispose();
  }

  void _startSensors() {
    _accelSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      _aX = e.x;
      _aY = e.y;
      _aZ = e.z;
      _updateHeading();
    }, onError: (_) {});

    _magSub = magnetometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen(
      (e) {
        _mX = e.x;
        _mY = e.y;
        _mZ = e.z;
        _magneticFieldStrength =
            sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
        _magAvailable = true;
        _updateHeading();
      },
      onError: (_) {
        _magAvailable = false;
        if (mounted) setState(() {});
      },
    );

    _gyroSub = gyroscopeEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen(
      (e) {
        _gX = e.x;
        _gY = e.y;
        _gZ = e.z;
        // Magnitude in rad/s → convert to deg/s
        _gyroDps =
            sqrt(e.x * e.x + e.y * e.y + e.z * e.z) * 180.0 / pi;
        if (mounted) setState(() {});
      },
      onError: (_) {
        _gyroAvailable = false;
      },
    );
  }

  void _updateHeading() {
    // Compute tilt-compensated compass heading.
    //
    // Accelerometer gives gravity vector (points DOWN).
    // Pitch = rotation around X-axis (forward tilt)
    // Roll  = rotation around Y-axis (side tilt)
    //
    // We normalize gravity first.
    final gravNorm = sqrt(_aX * _aX + _aY * _aY + _aZ * _aZ);
    if (gravNorm < 0.1) return;

    final gxN = _aX / gravNorm;
    final gyN = _aY / gravNorm;
    final gzN = _aZ / gravNorm;

    // Phone tilt from vertical (0° = phone perfectly upright)
    _tiltAngleDeg =
        acos(gzN.clamp(-1.0, 1.0)) * 180.0 / pi;

    // Tilt-compensated heading
    final pitch = atan2(gxN, sqrt(gyN * gyN + gzN * gzN));
    final roll = atan2(-gyN, gzN);

    final xH = _mX * cos(pitch) + _mZ * sin(pitch);
    final yH = _mX * sin(roll) * sin(pitch) +
        _mY * cos(roll) -
        _mZ * sin(roll) * cos(pitch);

    var heading = atan2(-yH, xH) * 180.0 / pi;
    if (heading < 0) heading += 360;
    _headingDeg = heading;

    // Smooth heading (alpha=0.15 for stability)
    if (!_hasSmoothed) {
      _smoothedHeading = heading;
      _hasSmoothed = true;
    } else {
      // Circular mean smoothing
      final delta = _angleDiff(heading, _smoothedHeading);
      _smoothedHeading = (_smoothedHeading + delta * 0.15 + 360) % 360;
    }

    // Update history for std-dev
    _headingHistory.add(_smoothedHeading);
    if (_headingHistory.length > 40) _headingHistory.removeAt(0);
    if (_headingHistory.length >= 5) {
      _headingStdDev = _computeCircularStdDev(_headingHistory);
    }

    // Reference heading delta
    if (_referenceHeading != null) {
      _headingDelta = _angleDiff(_smoothedHeading, _referenceHeading!);
    }

    if (mounted) setState(() {});
  }

  // Signed angular difference: result in -180 to +180
  double _angleDiff(double a, double b) {
    double d = a - b;
    while (d > 180) { d -= 360; }
    while (d < -180) { d += 360; }
    return d;
  }

  double _computeCircularStdDev(List<double> angles) {
    if (angles.length < 2) return 0;
    final sinSum = angles.fold<double>(0, (s, a) => s + sin(a * pi / 180));
    final cosSum = angles.fold<double>(0, (s, a) => s + cos(a * pi / 180));
    final r = sqrt(sinSum * sinSum + cosSum * cosSum) / angles.length;
    return sqrt(-2 * log(r.clamp(0.001, 1.0))) * 180.0 / pi;
  }

  // ── Reliability ──

  String _magneticStatus() {
    if (!_magAvailable) return 'NO_SENSOR';
    if (_magneticFieldStrength < 5) return 'NO_SIGNAL';
    if (_magneticFieldStrength < 20 || _magneticFieldStrength > 100) {
      return 'INTERFERENCE';
    }
    if (_headingStdDev > 20) return 'UNSTABLE';
    if (_tiltAngleDeg > 50) return 'TILT_WARNING';
    return 'RELIABLE';
  }

  Color _magneticColor() {
    switch (_magneticStatus()) {
      case 'RELIABLE':
        return Colors.green;
      case 'TILT_WARNING':
        return Colors.orange;
      case 'UNSTABLE':
        return Colors.orange;
      default:
        return Colors.red;
    }
  }

  String _phoneOrientation() {
    if (_tiltAngleDeg < 20) return 'Flat (horizontal) 📱↔';
    if (_tiltAngleDeg < 55) return 'Tilted ${_tiltAngleDeg.toStringAsFixed(0)}° 📱↗';
    if (_tiltAngleDeg < 80) return 'Nearly vertical 📱↑';
    return 'Vertical (portrait/pocket) 📱↑';
  }

  String _directionName(double deg) {
    const dirs = [
      'N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE',
      'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW'
    ];
    final idx = ((deg + 11.25) / 22.5).floor() % 16;
    return dirs[idx];
  }

  void _lockHeading() {
    setState(() => _referenceHeading = _smoothedHeading);
  }

  void _clearLock() {
    setState(() {
      _referenceHeading = null;
      _headingDelta = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _magneticStatus();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Test 9: PDR Heading'),
        backgroundColor: Colors.deepPurple,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // PDR Blindness explanation card
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.08),
                border: Border.all(color: Colors.red.shade300),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '⚠️ الـ PDR الحالي أعمى عن الاتجاه',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: Colors.red),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'PdrService يعد خطوات فقط (scalar distance).\n'
                    'لا يستخدم compass ولا gyroscope.\n'
                    'الـ marker يتحرك على المسار المحسوب بدون أي مراعاة للاتجاه الفعلي.\n\n'
                    'هذا الـ test يكشف: هل الـ magnetometer يمكن الاعتماد عليه؟',
                    style: TextStyle(fontSize: 12, height: 1.4),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Compass heading card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _magneticColor().withValues(alpha: 0.1),
                border: Border.all(color: _magneticColor(), width: 2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    'Compass Status: $status',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: _magneticColor(),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Compass needle
                  _CompassWidget(heading: _smoothedHeading),
                  const SizedBox(height: 8),

                  Text(
                    '${_smoothedHeading.toStringAsFixed(1)}° — ${_directionName(_smoothedHeading)}',
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Raw: ${_headingDeg.toStringAsFixed(1)}°  |  Stability σ=${_headingStdDev.toStringAsFixed(1)}°',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),

                  // Reference heading lock
                  const SizedBox(height: 12),
                  if (_referenceHeading == null)
                    OutlinedButton.icon(
                      onPressed: _lockHeading,
                      icon: const Icon(Icons.lock_outline, size: 16),
                      label: const Text('Lock as Reference Direction'),
                    )
                  else
                    Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: _headingDelta.abs() > 30
                                ? Colors.red.withValues(alpha: 0.1)
                                : Colors.blue.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            'Turn from reference: ${_headingDelta >= 0 ? '+' : ''}${_headingDelta.toStringAsFixed(1)}°',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: _headingDelta.abs() > 30
                                  ? Colors.red
                                  : Colors.blue,
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          onPressed: _clearLock,
                          icon: const Icon(Icons.lock_open, size: 16),
                          label: const Text('Clear Reference'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Magnetic field strength
            _sensorCard(
              'Magnetometer (compass)',
              'الـ Earth field: 25-65 µT. أكبر أو أصغر = تشويش',
              {
                'X': _mX,
                'Y': _mY,
                'Z': _mZ,
                '|field|': _magneticFieldStrength,
              },
              unit: 'µT',
              statusColor: _magneticColor(),
              statusText: status,
              warning: _magneticFieldStrength > 0 &&
                      (_magneticFieldStrength < 20 ||
                          _magneticFieldStrength > 100)
                  ? 'قيمة ${_magneticFieldStrength.toStringAsFixed(1)} µT خارج النطاق الطبيعي\n'
                      '→ قرّب الهاتف من معدن أو مغناطيس؟'
                  : null,
            ),

            // Accelerometer / phone orientation
            _sensorCard(
              'Accelerometer (gravity / orientation)',
              'يحدد اتجاه "أسفل" — لازم لتعويض التمايل في الـ compass',
              {
                'X': _aX,
                'Y': _aY,
                'Z': _aZ,
              },
              unit: 'm/s²',
              extraInfo:
                  'Phone orientation: ${_phoneOrientation()}\n'
                  'Tilt from vertical: ${_tiltAngleDeg.toStringAsFixed(1)}°'
                  '${_tiltAngleDeg > 50 ? '  ⚠️ تمايل كبير يؤثر على دقة الـ compass' : ''}',
            ),

            // Gyroscope
            _sensorCard(
              'Gyroscope (rotation rate)',
              'يقيس سرعة الدوران. يفيد لو الـ magnetometer غير موثوق',
              {
                'X (pitch)': _gX,
                'Y (roll)': _gY,
                'Z (yaw)': _gZ,
              },
              unit: 'rad/s',
              extraInfo:
                  !_gyroAvailable
                      ? '❌ Gyroscope غير متاح'
                      : 'Angular speed: ${_gyroDps.toStringAsFixed(1)} °/s'
                          '${_gyroDps > 20 ? '  ← يتحرك/يدور' : '  ← ثابت'}',
            ),

            const SizedBox(height: 12),

            // What would heading-aware PDR look like?
            Card(
              color: const Color(0xFFE8F5E9),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '💡 كيف نضيف الاتجاه للـ PDR؟',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'الآن: PDR يضيف stepLength على المسار بدون اتجاه\n\n'
                      'مع heading: كل خطوة → vector (stepLength × sin(heading), stepLength × cos(heading))\n'
                      'ثم نحسب أقرب نقطة على المسار من الـ position الجديدة\n\n'
                      'متطلبات:\n'
                      '• |field| بين 25-65 µT (لا يوجد تشويش)\n'
                      '• Stability σ < 10° (heading مستقر)\n'
                      '• Tilt < 50° (تمايل معقول)',
                      style: TextStyle(fontSize: 12, height: 1.4),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Icon(
                          _magneticFieldStrength > 20 &&
                                  _magneticFieldStrength < 100 &&
                                  _headingStdDev < 10
                              ? Icons.check_circle
                              : Icons.cancel,
                          color: _magneticFieldStrength > 20 &&
                                  _magneticFieldStrength < 100 &&
                                  _headingStdDev < 10
                              ? Colors.green
                              : Colors.red,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _magneticFieldStrength > 20 &&
                                  _magneticFieldStrength < 100 &&
                                  _headingStdDev < 10
                              ? 'الـ magnetometer في هذا الجهاز موثوق — يمكن إضافة heading للـ PDR'
                              : 'الـ magnetometer غير موثوق في هذا الجهاز/المكان — heading سيضيف ضوضاء',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Current heading summary for copy/paste
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Text(
                'Live Summary:\n'
                'Heading: ${_smoothedHeading.toStringAsFixed(1)}° (${_directionName(_smoothedHeading)})\n'
                '|B|: ${_magneticFieldStrength.toStringAsFixed(1)} µT\n'
                'Tilt: ${_tiltAngleDeg.toStringAsFixed(1)}°\n'
                'Heading σ: ${_headingStdDev.toStringAsFixed(1)}°\n'
                'Gyro: ${_gyroDps.toStringAsFixed(1)} °/s\n'
                'Status: $status',
                style: const TextStyle(
                    fontFamily: 'monospace', fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sensorCard(
    String title,
    String subtitle,
    Map<String, double> values, {
    String unit = '',
    Color? statusColor,
    String? statusText,
    String? warning,
    String? extraInfo,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.bold)),
                      Text(subtitle,
                          style: const TextStyle(
                              fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                ),
                if (statusText != null && statusColor != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.15),
                      border: Border.all(color: statusColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(statusText,
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: statusColor)),
                  ),
              ],
            ),
            if (warning != null)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(warning,
                    style:
                        const TextStyle(color: Colors.red, fontSize: 11)),
              ),
            const SizedBox(height: 8),
            ...values.entries.map((e) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      SizedBox(
                          width: 110,
                          child: Text(e.key,
                              style: const TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12))),
                      Text(
                        e.value.toStringAsFixed(2),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(unit,
                          style: const TextStyle(
                              fontSize: 10, color: Colors.grey)),
                    ],
                  ),
                )),
            if (extraInfo != null)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.blue.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(extraInfo,
                    style: const TextStyle(fontSize: 11, height: 1.4)),
              ),
          ],
        ),
      ),
    );
  }
}

// ── Simple compass widget ──
class _CompassWidget extends StatelessWidget {
  final double heading; // 0-360

  const _CompassWidget({required this.heading});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 120,
      height: 120,
      child: CustomPaint(
        painter: _CompassPainter(heading: heading),
      ),
    );
  }
}

class _CompassPainter extends CustomPainter {
  final double heading;
  _CompassPainter({required this.heading});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 4;

    // Circle
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.grey.shade200
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = Colors.grey.shade400
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Cardinal marks
    final textPainter = TextPainter(textDirection: TextDirection.ltr);
    for (final entry in {'N': 0.0, 'E': 90.0, 'S': 180.0, 'W': 270.0}
        .entries) {
      final angle = (entry.value - heading) * pi / 180.0;
      final pos = Offset(
        center.dx + (radius - 14) * sin(angle),
        center.dy - (radius - 14) * cos(angle),
      );
      textPainter.text = TextSpan(
        text: entry.key,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: entry.key == 'N' ? Colors.red : Colors.grey.shade700,
        ),
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        pos - Offset(textPainter.width / 2, textPainter.height / 2),
      );
    }

    // Needle — points to North (heading=0 means North is up)
    final northAngle = -heading * pi / 180.0;
    final needleLength = radius - 18;

    // Red tip (north)
    canvas.drawLine(
      center,
      Offset(
        center.dx + needleLength * sin(northAngle),
        center.dy - needleLength * cos(northAngle),
      ),
      Paint()
        ..color = Colors.red
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    // White tail (south)
    canvas.drawLine(
      center,
      Offset(
        center.dx - (needleLength * 0.6) * sin(northAngle),
        center.dy + (needleLength * 0.6) * cos(northAngle),
      ),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round,
    );

    // Center dot
    canvas.drawCircle(
        center,
        5,
        Paint()
          ..color = Colors.grey.shade800
          ..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(_CompassPainter old) => old.heading != heading;
}
