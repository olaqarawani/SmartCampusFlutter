// screens/diagnostics/test_10_heading_map_calibration.dart
//
// Test 10: Heading → Map calibration.
//
// The compass gives MAGNETIC heading (0 = magnetic north). The floor-plan image
// has its own "up", which points at some magnetic bearing (the building's
// orientation). This screen lets the user LOCK that relationship — the
// "map-north offset" — so the live navigation arrow points correctly ON THE MAP.
//
// Shows:
//   • magnetic heading (raw compass)
//   • map-north offset (the locked value)
//   • map heading = magnetic − offset  → 0 means "facing image-up"
//   • a live arrow drawn over a schematic map so the alignment is visible
//
// To calibrate: stand facing the direction that is UP on the building map, hold
// the phone flat with its top edge pointing forward, then tap "Lock". Fine-tune
// with ±5°. The value persists across app restarts (shared_preferences).

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../services/compass_service.dart';
import '../../widgets/common/app_header.dart';

class Test10HeadingMapCalibrationScreen extends StatefulWidget {
  const Test10HeadingMapCalibrationScreen({super.key});

  @override
  State<Test10HeadingMapCalibrationScreen> createState() =>
      _Test10HeadingMapCalibrationScreenState();
}

class _Test10HeadingMapCalibrationScreenState
    extends State<Test10HeadingMapCalibrationScreen> {
  final CompassService _compass = CompassService();
  Timer? _ui;

  // Manual direction locks: target map-angle → magnetic heading at press time.
  // A perpendicular pair (e.g. UP + RIGHT) fixes both offset AND handedness.
  final List<({double target, double mag})> _lockPts = [];
  bool _capturing = false; // true while averaging samples for a Lock

  @override
  void initState() {
    super.initState();
    _compass.loadPersistedOffset();
    _compass.start();
    // The compass updates internally on sensor events; poll it for display.
    _ui = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ui?.cancel();
    _compass.stop();
    super.dispose();
  }

  // Lock so the CURRENT facing corresponds to the given map direction
  // (UP=0°, RIGHT=90°, DOWN=180°, LEFT=270°). Records the point and recomputes
  // the full calibration (offset + handedness) from a perpendicular pair.
  Future<void> _lockDir(double targetDeg, String name) async {
    if (_capturing) return;
    if (!_compass.hasFix) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('No compass fix yet — move away from metal/interference'),
        duration: Duration(seconds: 2),
      ));
      return;
    }
    // Average the (tilt-corrected) magnetic heading over ~1.6 s as a CIRCULAR
    // mean — beats magnetometer noise so the locked offset is accurate instead
    // of a single noisy sample. Hold the phone steady while it captures.
    setState(() => _capturing = true);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text('Hold steady facing $name … capturing'),
      duration: const Duration(milliseconds: 1500),
    ));
    var s = 0.0, c = 0.0;
    var n = 0;
    final done = Completer<void>();
    Timer.periodic(const Duration(milliseconds: 80), (t) {
      if (_compass.hasFix) {
        final r = _compass.headingDeg * pi / 180.0;
        s += sin(r);
        c += cos(r);
        n++;
      }
      if (n >= 20 || t.tick > 30) {
        t.cancel();
        done.complete();
      }
    });
    await done.future;
    if (!mounted) return;
    setState(() => _capturing = false);
    if (n == 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Lost compass fix during capture — try again'),
      ));
      return;
    }
    final avgMag = (atan2(s, c) * 180.0 / pi + 360) % 360;
    _lockPts.add((target: targetDeg, mag: avgMag));
    if (_lockPts.length > 6) _lockPts.removeAt(0);
    await _recomputeCalibration();
    if (!mounted) return;
    final perp = _lockPts.length >= 2;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(perp
          ? '✓ Locked $name (avg ${avgMag.toStringAsFixed(0)}°) — handedness '
              '${_compass.mirrored ? "MIRRORED" : "normal"}'
          : '✓ Locked $name (avg ${avgMag.toStringAsFixed(0)}°). One direction is '
              'enough; lock a perpendicular one (e.g. RIGHT) to double-check.'),
      duration: const Duration(seconds: 3),
    ));
    setState(() {});
  }

  // Two-point solve: from any pair of locks ~90° apart, derive sign + offset so
  // all four directions agree (handles a mirrored compass automatically).
  Future<void> _recomputeCalibration() async {
    for (var i = _lockPts.length - 1; i >= 0; i--) {
      for (var j = i - 1; j >= 0; j--) {
        final dT = _signedDiff(_lockPts[i].target, _lockPts[j].target);
        if ((dT.abs() - 90).abs() < 35) {
          final dMag = _signedDiff(_lockPts[i].mag, _lockPts[j].mag);
          final sign = (dT.sign == dMag.sign) ? 1.0 : -1.0;
          final offset = sign * _lockPts[i].mag - _lockPts[i].target;
          await _compass.setCalibration(sign, offset);
          return;
        }
      }
    }
    // Only one direction so far → single-point, keep current handedness.
    final p = _lockPts.last;
    await _compass.setCalibration(
        _compass.headingSign, _compass.headingSign * p.mag - p.target);
  }

  double _signedDiff(double a, double b) {
    var d = (a - b) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  Widget _dirBtn(String label, double target) => ElevatedButton(
        onPressed: _capturing ? null : () => _lockDir(target, label),
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.deepPurple,
          foregroundColor: Colors.white,
          minimumSize: const Size.fromHeight(44),
        ),
        child: Text(_capturing ? 'Capturing…' : 'Lock $label'),
      );

  Future<void> _nudge(double d) async {
    await _compass.nudgeMapNorthOffset(d);
    if (mounted) setState(() {});
  }

  Future<void> _reset() async {
    _lockPts.clear();
    await _compass.clearMapNorth();
    if (mounted) setState(() {});
  }

  String _reliability() {
    if (!_compass.hasFix) return 'NO FIX';
    final f = _compass.fieldUt;
    if (f < 20 || f > 100) return 'INTERFERENCE';
    if (_compass.tiltDeg > 50) return 'TILT > 50°';
    return 'OK';
  }

  Color _reliabilityColor() =>
      _reliability() == 'OK' ? Colors.green : Colors.orange;

  // Nearest map cardinal for the current map heading (0 = up, clockwise).
  String _facingLabel(double mapHeading) {
    final h = (mapHeading % 360 + 360) % 360;
    if (h >= 315 || h < 45) return 'UP ↑';
    if (h < 135) return 'RIGHT →';
    if (h < 225) return 'DOWN ↓';
    return 'LEFT ←';
  }

  @override
  Widget build(BuildContext context) {
    final mag = _compass.headingDeg;
    final off = _compass.mapNorthOffsetDeg;
    final mapH = _compass.mapHeadingDeg;
    final calibrated = _compass.headingCalibrated;

    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 10: Heading → Map', showBackButton: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Instructions
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.deepPurple.withValues(alpha: 0.08),
                border: Border.all(color: Colors.deepPurple.shade200),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'كيف تعايري الاتجاه:\n'
                '1) قفي بحيث تنظري للاتجاه الذي يمثل "أعلى" الخريطة (UP).\n'
                '2) امسكي الهاتف أفقياً وطرفه العلوي للأمام.\n'
                '3) اضغطي Lock. اضبطي بدقة بـ ±5°.\n\n'
                'After locking, the blue arrow below should point UP, and the '
                'live navigation arrow will be correct on the map.',
                style: TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
            const SizedBox(height: 14),

            // Live arrow over a schematic map
            Center(
              child: _MapArrow(mapHeadingDeg: calibrated ? mapH : mag),
            ),
            const SizedBox(height: 6),
            Center(
              child: Text(
                calibrated
                    ? 'Arrow = MAP heading ${mapH.toStringAsFixed(0)}°'
                    : 'Arrow = RAW magnetic ${mag.toStringAsFixed(0)}° (not calibrated)',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 6),
            Center(
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: (calibrated ? Colors.green : Colors.orange)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  calibrated
                      ? 'You are facing: ${_facingLabel(mapH)}'
                      : 'Lock first to read map directions',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: calibrated
                        ? Colors.green.shade800
                        : Colors.orange.shade800,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            const Center(
              child: Text(
                'Verify: face UP→arrow up · RIGHT→right · DOWN→down · LEFT→left',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
            const SizedBox(height: 14),

            // Numeric readouts
            _row('Magnetic heading', '${mag.toStringAsFixed(1)}°'),
            _row('Map-north offset',
                off == null ? '— (not set)' : '${off.toStringAsFixed(1)}°'),
            _row('Map heading (sign·mag − offset)',
                calibrated ? '${mapH.toStringAsFixed(1)}°' : '—'),
            _row(
                'Handedness',
                calibrated
                    ? (_compass.mirrored ? 'MIRRORED (−)' : 'normal (+)')
                    : '—'),
            _row('Field strength', '${_compass.fieldUt.toStringAsFixed(0)} µT'),
            _row('Tilt', '${_compass.tiltDeg.toStringAsFixed(0)}°'),
            Row(
              children: [
                const SizedBox(
                    width: 180,
                    child: Text('Compass reliability',
                        style: TextStyle(fontSize: 13))),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _reliabilityColor().withValues(alpha: 0.15),
                    border: Border.all(color: _reliabilityColor()),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_reliability(),
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _reliabilityColor())),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Controls — face a known map direction and tap the matching button.
            const Text(
              'Face a known map direction, then tap its button:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: _dirBtn('▲ UP', 0)),
                const SizedBox(width: 6),
                Expanded(child: _dirBtn('► RIGHT', 90)),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(child: _dirBtn('▼ DOWN', 180)),
                const SizedBox(width: 6),
                Expanded(child: _dirBtn('◄ LEFT', 270)),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: calibrated ? () => _nudge(-5) : null,
                    child: const Text('−5°'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: calibrated ? () => _nudge(5) : null,
                    child: const Text('+5°'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: calibrated ? _reset : null,
                    style:
                        OutlinedButton.styleFrom(foregroundColor: Colors.red),
                    child: const Text('Reset'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Text(
                'Live Summary:\n'
                'magnetic=${mag.toStringAsFixed(1)}°\n'
                'offset=${off?.toStringAsFixed(1) ?? "—"}\n'
                'mapHeading=${calibrated ? mapH.toStringAsFixed(1) : "—"}°\n'
                'field=${_compass.fieldUt.toStringAsFixed(1)}µT  tilt=${_compass.tiltDeg.toStringAsFixed(1)}°\n'
                'reliability=${_reliability()}  (persists across restarts)',
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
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
                width: 180,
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

// ── Arrow over a schematic "map" (top = image-up). The arrow points along the
// given map heading (0 = up, clockwise), so when calibration is correct and the
// user faces map-up, the arrow points straight up. ──
class _MapArrow extends StatelessWidget {
  final double mapHeadingDeg;
  const _MapArrow({required this.mapHeadingDeg});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 160,
      height: 160,
      child: CustomPaint(painter: _MapArrowPainter(mapHeadingDeg)),
    );
  }
}

class _MapArrowPainter extends CustomPainter {
  final double headingDeg;
  _MapArrowPainter(this.headingDeg);

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromLTWH(0, 0, size.width, size.height);
    final center = r.center;

    // Map frame
    canvas.drawRRect(
      RRect.fromRectAndRadius(r.deflate(2), const Radius.circular(10)),
      Paint()
        ..color = Colors.grey.shade100
        ..style = PaintingStyle.fill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(r.deflate(2), const Radius.circular(10)),
      Paint()
        ..color = Colors.grey.shade400
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Four map cardinals around the frame.
    void label(String s, Offset pos) {
      final tp = TextPainter(
        text: TextSpan(
          text: s,
          style: TextStyle(
              fontSize: 11,
              color: Colors.grey.shade700,
              fontWeight: FontWeight.bold),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos - Offset(tp.width / 2, tp.height / 2));
    }

    label('UP', Offset(center.dx, 12));
    label('DOWN', Offset(center.dx, size.height - 12));
    label('LEFT', Offset(18, center.dy));
    label('RIGHT', Offset(size.width - 20, center.dy));

    // Arrow along heading (0 = up, clockwise positive)
    final rad = headingDeg * pi / 180.0;
    final dir = Offset(sin(rad), -cos(rad));
    final len = size.width / 2 - 26;
    final tip = center + dir * len;
    final tail = center - dir * (len * 0.5);

    final paint = Paint()
      ..color = Colors.blue
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(tail, tip, paint);

    // Arrowhead
    final left = tip - _rotate(dir, 2.5) * 14.0;
    final right = tip - _rotate(dir, -2.5) * 14.0;
    final head = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo(left.dx, left.dy)
      ..lineTo(right.dx, right.dy)
      ..close();
    canvas.drawPath(head, Paint()..color = Colors.blue);

    canvas.drawCircle(center, 4, Paint()..color = Colors.blue.shade900);
  }

  Offset _rotate(Offset v, double a) =>
      Offset(v.dx * cos(a) - v.dy * sin(a), v.dx * sin(a) + v.dy * cos(a));

  @override
  bool shouldRepaint(_MapArrowPainter old) => old.headingDeg != headingDeg;
}
