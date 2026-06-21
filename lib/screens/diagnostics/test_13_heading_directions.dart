// screens/diagnostics/test_13_heading_directions.dart
//
// Test 13: 8-direction heading calibration.
//
// The phone compass is often biased and even NON-LINEARLY distorted indoors, so
// a single offset isn't enough. Here the user faces each known MAP direction
// (Up/N, NE, Right/E, SE, Down/S, SW, Left/W, NW), holds steady ~2 s while the
// app averages the magnetic heading samples, and stores a per-direction
// calibration table. The live heading is then corrected by circular
// interpolation of that table — used everywhere (arrow, PDR, Test 11/12).
//
//   • No guessing direction from movement.
//   • No route binding.
//   • No corridor snapping.
//   • Just: measure the compass at fixed directions → build a correction table.

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../services/compass_service.dart';
import '../../widgets/common/app_header.dart';

class Test13HeadingDirectionsScreen extends StatefulWidget {
  const Test13HeadingDirectionsScreen({super.key});

  @override
  State<Test13HeadingDirectionsScreen> createState() =>
      _Test13HeadingDirectionsScreenState();
}

class _Test13HeadingDirectionsScreenState
    extends State<Test13HeadingDirectionsScreen> {
  static const List<(String, double)> _dirs = [
    ('▲ N / Up', 0),
    ('◥ NE', 45),
    ('► E / Right', 90),
    ('◢ SE', 135),
    ('▼ S / Down', 180),
    ('◣ SW', 225),
    ('◄ W / Left', 270),
    ('◤ NW', 315),
  ];

  final CompassService _compass = CompassService();
  Timer? _ui;

  // target map angle → averaged measured magnetic heading
  final Map<double, double> _measured = {};

  Timer? _capture;
  double? _capturingTarget;
  String _capturingName = '';
  int _captureMs = 0;
  final List<double> _samples = [];

  @override
  void initState() {
    super.initState();
    _compass.loadPersistedOffset();
    _compass.start();
    _ui = Timer.periodic(const Duration(milliseconds: 100),
        (_) => mounted ? setState(() {}) : null);
  }

  @override
  void dispose() {
    _ui?.cancel();
    _capture?.cancel();
    _compass.stop();
    super.dispose();
  }

  void _startCapture(double target, String name) {
    if (_capturingTarget != null) return;
    if (!_compass.hasFix) {
      _toast('No compass fix yet — move away from metal/interference');
      return;
    }
    _samples.clear();
    setState(() {
      _capturingTarget = target;
      _capturingName = name;
      _captureMs = 2000;
    });
    _capture = Timer.periodic(const Duration(milliseconds: 80), (t) {
      _samples.add(_compass.headingDeg); // RAW magnetic
      _captureMs -= 80;
      if (_captureMs <= 0) {
        t.cancel();
        final avg = _circularMean(_samples);
        // QUALITY GATE: reject the capture if the heading wasn't steady or the
        // field is out of Earth's range — those samples produce a bad table and
        // are the root cause of non-repeatable headings.
        final sigma = _circularStd(_samples);
        final field = _compass.fieldUt;
        if (sigma > 12 || field < 20 || field > 100) {
          setState(() => _capturingTarget = null);
          _toast('⚠ Unstable (σ=${sigma.toStringAsFixed(0)}°, '
              'field=${field.toStringAsFixed(0)}µT). Hold the phone FLAT & steady, '
              'do a figure-8 first, then recapture. NOT saved.');
          return;
        }
        setState(() {
          _measured[target] = avg;
          _capturingTarget = null;
        });
        _toast(
            '✓ $name: ${avg.toStringAsFixed(1)}° (σ=${sigma.toStringAsFixed(0)}°)');
      } else {
        setState(() {});
      }
    });
  }

  double _circularMean(List<double> degs) {
    if (degs.isEmpty) return 0;
    double s = 0, c = 0;
    for (final d in degs) {
      final r = d * pi / 180.0;
      s += sin(r);
      c += cos(r);
    }
    return (atan2(s, c) * 180.0 / pi + 360) % 360;
  }

  // Circular standard deviation (deg) — how steady the heading was during capture.
  double _circularStd(List<double> degs) {
    if (degs.length < 2) return 0;
    double s = 0, c = 0;
    for (final d in degs) {
      final r = d * pi / 180.0;
      s += sin(r);
      c += cos(r);
    }
    final rBar = sqrt(s * s + c * c) / degs.length;
    return sqrt(-2 * log(rBar.clamp(1e-6, 1.0))) * 180.0 / pi;
  }

  Future<void> _saveApply() async {
    if (_measured.length < 2) {
      _toast('Capture at least 2 directions (e.g. Up and Right)');
      return;
    }
    final table = _measured.entries
        .map((e) => (target: e.key, measured: e.value))
        .toList();
    await _compass.setCalibrationTable(table);
    if (!mounted) return;
    final rms = _compass.headingFitRmsDeg;
    if (rms != null && !_compass.usingLinearFit) {
      _toast('⚠ Saved, but the captures don\'t fit a straight line '
          '(residual ${rms.toStringAsFixed(0)}°). A direction is likely '
          'mis-aimed or distorted — recapture it. Piecewise fallback in use.');
    } else {
      _toast('✓ Saved & applied — ${_compass.calibrationSummary}');
    }
    setState(() {});
  }

  Future<void> _reset() async {
    await _compass.clearMapNorth();
    _measured.clear();
    if (mounted) setState(() {});
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), duration: const Duration(seconds: 2)));

  String _facing(double mapHeading) {
    final h = (mapHeading % 360 + 360) % 360;
    const names = ['UP', 'NE', 'RIGHT', 'SE', 'DOWN', 'SW', 'LEFT', 'NW'];
    return names[(((h + 22.5) % 360) / 45).floor() % 8];
  }

  @override
  Widget build(BuildContext context) {
    final mag = _compass.headingDeg;
    final mapH = _compass.mapHeadingDeg;
    final applied = _compass.usingTable;

    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 13: 8-Direction Heading', showBackButton: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.deepPurple.withValues(alpha: 0.08),
                border: Border.all(color: Colors.deepPurple.shade200),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                '⚠ FIRST: wave the phone in a big FIGURE-8 a few times to '
                'calibrate the magnetometer. Then stand in ONE spot and keep the '
                'phone FLAT (screen up) for every capture.\n\n'
                '1) Face a known map direction (use a fixed landmark, not a guess).\n'
                '2) Tap that direction and hold FLAT & steady ~2 s.\n'
                '3) Repeat for all directions WITHOUT changing your spot.\n'
                '4) Save & Apply.\n\n'
                'Captures with an unstable heading or out-of-range field are '
                'rejected (they would corrupt the table).',
                style: TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
            const SizedBox(height: 14),

            // Live arrow + corrected heading
            Center(child: _Arrow(headingDeg: applied ? mapH : mag)),
            const SizedBox(height: 6),
            Center(
              child: Text(
                applied
                    ? 'Corrected map heading ${mapH.toStringAsFixed(0)}°  ·  facing ${_facing(mapH)}'
                    : 'Not applied yet — arrow shows RAW magnetic ${mag.toStringAsFixed(0)}°',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 8),

            // Live readouts
            _row('Magnetic heading', '${mag.toStringAsFixed(1)}°'),
            _row('Field strength', '${_compass.fieldUt.toStringAsFixed(0)} µT'),
            _row('Tilt', '${_compass.tiltDeg.toStringAsFixed(0)}°'),
            _row('Compass fix', _compass.hasFix ? 'OK' : 'NO FIX'),
            _row('Calibration',
                applied ? 'applied (${_measured.length} dirs)' : '—'),
            if (applied)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  'Fit: ${_compass.calibrationSummary}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: _compass.usingLinearFit
                        ? Colors.green.shade700
                        : Colors.orange.shade800,
                  ),
                ),
              ),
            const SizedBox(height: 12),

            // Capture-in-progress banner
            if (_capturingTarget != null)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '⏳ Hold steady facing $_capturingName … '
                  '${(_captureMs / 1000).toStringAsFixed(1)}s '
                  '(${_samples.length} samples)',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.deepOrange),
                ),
              ),

            // Direction capture grid
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 3.0,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: _dirs.map((d) {
                final captured = _measured.containsKey(d.$2);
                final busy = _capturingTarget != null;
                return ElevatedButton(
                  onPressed: busy ? null : () => _startCapture(d.$2, d.$1),
                  style: ElevatedButton.styleFrom(
                    backgroundColor:
                        captured ? Colors.green : Colors.deepPurple,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    captured
                        ? '${d.$1}  ✓\n${_measured[d.$2]!.toStringAsFixed(0)}°'
                        : d.$1,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 12),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _saveApply,
                    icon: const Icon(Icons.save),
                    label: const Text('Save & Apply'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                      minimumSize: const Size.fromHeight(46),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: _reset,
                    style:
                        OutlinedButton.styleFrom(foregroundColor: Colors.red),
                    child: const Text('Reset'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
                width: 160,
                child: Text(label, style: const TextStyle(fontSize: 13))),
            Text(value,
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'monospace')),
          ],
        ),
      );
}

// Arrow pointing along the given map heading (0 = up, clockwise).
class _Arrow extends StatelessWidget {
  final double headingDeg;
  const _Arrow({required this.headingDeg});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 150,
      height: 150,
      child: CustomPaint(painter: _ArrowPainter(headingDeg)),
    );
  }
}

class _ArrowPainter extends CustomPainter {
  final double headingDeg;
  _ArrowPainter(this.headingDeg);

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(0, 0, size.width, size.height);
    final center = r.center;
    canvas.drawRRect(
      RRect.fromRectAndRadius(r.deflate(2), const Radius.circular(10)),
      Paint()..color = Colors.grey.shade100,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(r.deflate(2), const Radius.circular(10)),
      Paint()
        ..color = Colors.grey.shade400
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    void label(String s, Offset p) {
      final tp = TextPainter(
        text: TextSpan(
            text: s,
            style: TextStyle(
                fontSize: 11,
                color: Colors.grey.shade700,
                fontWeight: FontWeight.bold)),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
    }

    label('UP', Offset(center.dx, 12));
    label('DOWN', Offset(center.dx, size.height - 12));
    label('LEFT', Offset(16, center.dy));
    label('RIGHT', Offset(size.width - 18, center.dy));

    final rad = headingDeg * pi / 180.0;
    final dir = Offset(sin(rad), -cos(rad));
    final len = size.width / 2 - 28;
    final tip = center + dir * len;
    final tail = center - dir * (len * 0.5);
    canvas.drawLine(
      tail,
      tip,
      Paint()
        ..color = Colors.blue
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    Offset rot(Offset v, double a) =>
        Offset(v.dx * cos(a) - v.dy * sin(a), v.dx * sin(a) + v.dy * cos(a));
    final head = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo((tip - rot(dir, 2.5) * 14.0).dx, (tip - rot(dir, 2.5) * 14.0).dy)
      ..lineTo(
          (tip - rot(dir, -2.5) * 14.0).dx, (tip - rot(dir, -2.5) * 14.0).dy)
      ..close();
    canvas.drawPath(head, Paint()..color = Colors.blue);
    canvas.drawCircle(center, 4, Paint()..color = Colors.blue.shade900);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.headingDeg != headingDeg;
}
