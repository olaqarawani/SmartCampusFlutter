// screens/diagnostics/test_11_pdr_step_movement.dart
//
// Test 11: PDR step movement + deep step-detection diagnostics.
//
// Answers exactly WHY the marker does/doesn't move:
//   • Is the accelerometer stream alive?            → sample counter ticking up
//   • Does the phone detect motion?                 → raw + high-passed magnitude
//   • Are peaks found, and accepted or rejected?    → live peak log with reasons
//   • What phase is the detector in?                → idle / confirming / walking
//   • Per accepted step: length, heading, Δpx/Δpy, pixel move, new (px,py)
//   • Independent cross-check                       → a simple raw detector count
//
// It drives the REAL pipeline (PdrService + CompassService + FusionEngine),
// seeded at a fixed floor-2 position.

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../../config/map_calibration.dart';
import '../../services/pdr_service.dart';
import '../../services/compass_service.dart';
import '../../services/fusion_engine.dart';
import '../../widgets/common/app_header.dart';

class Test11PdrStepMovementScreen extends StatefulWidget {
  const Test11PdrStepMovementScreen({super.key});

  @override
  State<Test11PdrStepMovementScreen> createState() =>
      _Test11PdrStepMovementScreenState();
}

class _StepLog {
  final int n;
  final double lenM;
  final double? heading;
  final double dpx, dpy, move, px, py;
  const _StepLog(this.n, this.lenM, this.heading, this.dpx, this.dpy, this.move,
      this.px, this.py);
}

class _PeakLog {
  final double peak;
  final bool accepted;
  final String? reason;
  const _PeakLog(this.peak, this.accepted, this.reason);
}

class _Test11PdrStepMovementScreenState
    extends State<Test11PdrStepMovementScreen> {
  static const int _floor = 2;
  static const double _seedPx = 170, _seedPy = 300;

  final PdrService _pdr = PdrService();
  final CompassService _compass = CompassService();
  final FusionEngine _fusion = FusionEngine();

  final List<_StepLog> _logs = [];
  final List<_PeakLog> _peaks = [];
  double _cumPx = 0;
  bool _running = false;
  Timer? _ui;

  // Independent raw step detector (cross-check that the phone sees motion).
  StreamSubscription<AccelerometerEvent>? _rawSub;
  double _rawGravity = 0;
  bool _hasRawGravity = false;
  double _rawDyn = 0;
  bool _rawAbove = false;
  DateTime? _rawLastStep;
  int _rawSteps = 0;
  static const double _rawThreshold = 0.8;

  @override
  void dispose() {
    _ui?.cancel();
    _pdr.stop();
    _compass.stop();
    _rawSub?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    await _compass.loadPersistedOffset();
    final s = MapCalibration.pxPerMeter(_floor);
    _fusion.pixelsPerMeterX = s.$1;
    _fusion.pixelsPerMeterY = s.$2;
    _fusion.reset(startPx: _seedPx, startPy: _seedPy, startFloor: _floor);
    _logs.clear();
    _peaks.clear();
    _cumPx = 0;
    _rawSteps = 0;
    _hasRawGravity = false;
    _rawAbove = false;
    _rawLastStep = null;

    _pdr.onPeakEvent = (peak, accepted, reason) {
      _peaks.insert(0, _PeakLog(peak, accepted, reason));
      if (_peaks.length > 12) _peaks.removeLast();
    };
    _compass.start();
    _pdr.start(_onStep);
    _rawSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 20),
    ).listen(_onRawSample);
    _ui = Timer.periodic(const Duration(milliseconds: 150),
        (_) => mounted ? setState(() {}) : null);
    setState(() => _running = true);
  }

  void _stop() {
    _pdr.stop();
    _compass.stop();
    _rawSub?.cancel();
    _rawSub = null;
    _pdr.onPeakEvent = null;
    _ui?.cancel();
    setState(() => _running = false);
  }

  // Dead-simple independent detector: high-pass + upward threshold crossing with
  // a 300 ms refractory period. Less accurate, but proves the phone sees motion.
  void _onRawSample(AccelerometerEvent e) {
    final mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    if (!_hasRawGravity) {
      _rawGravity = mag;
      _hasRawGravity = true;
    } else {
      _rawGravity += 0.02 * (mag - _rawGravity);
    }
    _rawDyn += 0.35 * ((mag - _rawGravity) - _rawDyn);
    if (_rawDyn > _rawThreshold && !_rawAbove) {
      _rawAbove = true;
      final now = DateTime.now();
      if (_rawLastStep == null ||
          now.difference(_rawLastStep!).inMilliseconds > 300) {
        _rawSteps++;
        _rawLastStep = now;
      }
    } else if (_rawDyn < _rawThreshold * 0.4 && _rawAbove) {
      _rawAbove = false;
    }
  }

  void _onStep(PdrStep s) {
    final heading = _compass.hasFix ? _compass.mapHeadingDeg : null;
    final preX = _fusion.px ?? _seedPx, preY = _fusion.py ?? _seedPy;
    _fusion.onStep(stepMeters: s.stepLengthMeters, mapHeadingDeg: heading);
    final postX = _fusion.px ?? preX, postY = _fusion.py ?? preY;
    final dpx = postX - preX, dpy = postY - preY;
    final move = sqrt(dpx * dpx + dpy * dpy);
    _cumPx += move;
    _logs.insert(
        0,
        _StepLog(s.totalSteps, s.stepLengthMeters, heading, dpx, dpy, move,
            postX, postY));
    if (_logs.length > 40) _logs.removeLast();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scale = MapCalibration.pxPerMeter(_floor);
    final heading = _compass.hasFix ? _compass.mapHeadingDeg : null;
    final streamAlive = _running && _pdr.sampleCount > 0;

    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 11: PDR Step Movement', showBackButton: true),
      body: ListView(
        padding: const EdgeInsets.all(10),
        children: [
          // Step counters
          Row(
            children: [
              Expanded(
                  child: _stat(
                      'PDR steps', '${_pdr.stepCount}', Colors.green.shade700)),
              Expanded(child: _stat('Raw-detector', '$_rawSteps', Colors.blue)),
              Expanded(
                  child: _stat('Walked', '${_cumPx.toStringAsFixed(0)} px',
                      Colors.brown)),
            ],
          ),
          const SizedBox(height: 8),

          // Sensor / detector health
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: (streamAlive ? Colors.green : Colors.red)
                  .withValues(alpha: 0.08),
              border: Border.all(
                  color: streamAlive ? Colors.green : Colors.red.shade300),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  streamAlive
                      ? '✓ Accelerometer stream ALIVE (${_pdr.sampleCount} samples)'
                      : (_running
                          ? '⏳ waiting for sensor data…'
                          : 'Tap Start.'),
                  style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: streamAlive ? Colors.green.shade800 : Colors.red),
                ),
                const SizedBox(height: 4),
                Text('phase: ${_pdr.phaseLabel}',
                    style: const TextStyle(fontSize: 12)),
                Text(
                  'raw |accel|=${_pdr.lastRawMag.toStringAsFixed(2)}   '
                  'gravity=${_pdr.gravityMag.toStringAsFixed(2)}   '
                  'dynamic=${_pdr.lastDynMag.toStringAsFixed(2)}',
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
                Text(
                  'thresholds: step>${_pdr.stepThreshold.toStringAsFixed(1)}  '
                  'release<${_pdr.releaseThreshold.toStringAsFixed(1)}',
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
                Text(
                  'heading: ${heading == null ? "— (no fix)" : "${heading.toStringAsFixed(0)}° ${_compass.headingCalibrated ? "(map)" : "(raw — run Test 10)"}"}',
                  style: const TextStyle(fontSize: 12),
                ),
                Text(
                  'step length ${_pdr.stepLength.toStringAsFixed(2)} m  ·  '
                  'scale x=${scale.$1.toStringAsFixed(1)} y=${scale.$2.toStringAsFixed(1)} px/m  ·  '
                  'marker (${(_fusion.px ?? _seedPx).toStringAsFixed(0)},${(_fusion.py ?? _seedPy).toStringAsFixed(0)})',
                  style: const TextStyle(fontSize: 11, color: Colors.black54),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),

          // Controls
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _running ? null : _start,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _running ? _stop : null,
                  icon: const Icon(Icons.stop),
                  label: const Text('Stop'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Peak event log
          const Text('Peak events (most recent first)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 4),
          if (_peaks.isEmpty)
            const Text('No peaks yet. Walk a few steps.',
                style: TextStyle(color: Colors.grey, fontSize: 12))
          else
            ..._peaks.map((p) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Row(
                    children: [
                      Icon(p.accepted ? Icons.check_circle : Icons.cancel,
                          size: 13,
                          color: p.accepted ? Colors.green : Colors.orange),
                      const SizedBox(width: 4),
                      Text('peak ${p.peak.toStringAsFixed(1)}  ',
                          style: const TextStyle(
                              fontSize: 11, fontFamily: 'monospace')),
                      Expanded(
                        child: Text(p.reason ?? '',
                            style: const TextStyle(
                                fontSize: 11, color: Colors.black54)),
                      ),
                    ],
                  ),
                )),
          const SizedBox(height: 12),

          // Per-step movement table
          const Text('Per-step movement',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 4),
          Container(
            color: Colors.grey.shade200,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: const Row(children: [
              _Cell('#', 26, bold: true),
              _Cell('len', 40, bold: true),
              _Cell('head', 46, bold: true),
              _Cell('Δpx', 48, bold: true),
              _Cell('Δpy', 48, bold: true),
              _Cell('move', 44, bold: true),
              _Cell('new (x,y)', 92, bold: true),
            ]),
          ),
          if (_logs.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Text('Walk — each step logs Δx/Δy + pixel movement.',
                  style: TextStyle(color: Colors.grey, fontSize: 12)),
            )
          else
            ..._logs.map((l) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 0, vertical: 5),
                  decoration: BoxDecoration(
                    border:
                        Border(bottom: BorderSide(color: Colors.grey.shade200)),
                  ),
                  child: Row(children: [
                    _Cell('${l.n}', 26),
                    _Cell(l.lenM.toStringAsFixed(2), 40),
                    _Cell(
                        l.heading == null
                            ? '—'
                            : '${l.heading!.toStringAsFixed(0)}°',
                        46),
                    _Cell(l.dpx.toStringAsFixed(1), 48),
                    _Cell(l.dpy.toStringAsFixed(1), 48),
                    _Cell(l.move.toStringAsFixed(1), 44),
                    _Cell(
                        '${l.px.toStringAsFixed(0)},${l.py.toStringAsFixed(0)}',
                        92),
                  ]),
                )),
        ],
      ),
    );
  }

  Widget _stat(String label, String value, Color color) => Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          children: [
            Text(value,
                style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.bold, color: color)),
            Text(label,
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
          ],
        ),
      );
}

class _Cell extends StatelessWidget {
  final String text;
  final double width;
  final bool bold;
  const _Cell(this.text, this.width, {this.bold = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Text(
        text,
        style: TextStyle(
          fontFamily: 'monospace',
          fontSize: 11,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }
}
