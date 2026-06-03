// screens/diagnostics/test_2_step_detection.dart
//
// اختبار #2: Step Detection — مع log كل peak مكتشف
//
// الهدف:
//   - نعرف بالضبط متى الـ PDR يحسب خطوة
//   - نعرف بالضبط متى ما يحسب (ولماذا)
//   - نشوف هل الـ confirmation logic شغّال
//
// كيف تستخدمي:
//   1. اضغطي START
//   2. نفّذي test scenario (واقفة / مشي / حركة يد)
//   3. شوفي الـ log: كل peak كيف اتعامل معاه

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

class _PeakEvent {
  final DateTime time;
  final double magnitude;
  final String decision; // 'COUNTED' | 'IGNORED (out of cadence)' | 'CONFIRM (n/2)'
  final String reason;
  _PeakEvent(this.time, this.magnitude, this.decision, this.reason);
}

class Test2StepDetectionScreen extends StatefulWidget {
  const Test2StepDetectionScreen({super.key});

  @override
  State<Test2StepDetectionScreen> createState() =>
      _Test2StepDetectionScreenState();
}

class _Test2StepDetectionScreenState extends State<Test2StepDetectionScreen> {
  StreamSubscription? _accelSub;

  // Tunable parameters (نفس اللي في pdr_service.dart)
  double _stepThreshold = 1.5;
  double _stepMinInterval = 0.45;
  double _stepMaxInterval = 1.20;
  int _walkConfirmPeaks = 3;
  final double _idleTimeoutSec = 2.0;

  // State
  bool _running = false;
  bool _wasAbove = false;
  DateTime _lastPeakTime = DateTime.fromMillisecondsSinceEpoch(0);
  int _consecutivePeaks = 0;
  bool _isWalking = false;
  int _stepCount = 0;
  int _totalPeaks = 0;
  int _ignoredPeaks = 0;

  final List<_PeakEvent> _log = [];
  static const int _logSize = 30;

  // Latest magnitude (for live display)
  double _currentMag = 0;
  double _peakHeldMax = 0;

  void _start() {
    setState(() {
      _running = true;
      _wasAbove = false;
      _lastPeakTime = DateTime.fromMillisecondsSinceEpoch(0);
      _consecutivePeaks = 0;
      _isWalking = false;
      _stepCount = 0;
      _totalPeaks = 0;
      _ignoredPeaks = 0;
      _log.clear();
    });

    _accelSub = userAccelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 20),
    ).listen(_onAccel);
  }

  void _stop() {
    _accelSub?.cancel();
    _accelSub = null;
    setState(() => _running = false);
  }

  @override
  void dispose() {
    _accelSub?.cancel();
    super.dispose();
  }

  void _onAccel(UserAccelerometerEvent e) {
    final mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    _currentMag = mag;
    final now = DateTime.now();

    // Idle reset
    final sinceLastPeak =
        now.difference(_lastPeakTime).inMilliseconds / 1000.0;
    if (_isWalking && sinceLastPeak > _idleTimeoutSec) {
      _addLog(now, 0, 'IDLE TIMEOUT',
          'No peak in ${sinceLastPeak.toStringAsFixed(1)}s → reset walking state');
      _isWalking = false;
      _consecutivePeaks = 0;
    }

    // Peak detection
    if (mag > _stepThreshold && !_wasAbove) {
      _wasAbove = true;
      _peakHeldMax = mag;
    } else if (_wasAbove) {
      if (mag > _peakHeldMax) _peakHeldMax = mag;
      if (mag < _stepThreshold * 0.4) {
        _wasAbove = false;
        _processPeak(now, _peakHeldMax);
        _peakHeldMax = 0;
      }
    }

    if (mounted) setState(() {});
  }

  void _processPeak(DateTime peakTime, double peakMag) {
    _totalPeaks++;
    final dt = _lastPeakTime.millisecondsSinceEpoch == 0
        ? 999.0
        : peakTime.difference(_lastPeakTime).inMilliseconds / 1000.0;
    _lastPeakTime = peakTime;

    final inCadence = dt >= _stepMinInterval && dt <= _stepMaxInterval;

    if (!inCadence) {
      _ignoredPeaks++;
      _consecutivePeaks = 1;
      _addLog(peakTime, peakMag, 'IGNORED',
          'Cadence ${dt.toStringAsFixed(2)}s outside [$_stepMinInterval-$_stepMaxInterval]s');
      return;
    }

    _consecutivePeaks++;

    if (!_isWalking) {
      if (_consecutivePeaks >= _walkConfirmPeaks) {
        _isWalking = true;
        _stepCount += _walkConfirmPeaks;
        _addLog(peakTime, peakMag, 'WALK CONFIRMED',
            'Got $_consecutivePeaks consecutive peaks in cadence. Counted as $_walkConfirmPeaks steps.');
      } else {
        _addLog(peakTime, peakMag, 'PENDING',
            '$_consecutivePeaks/$_walkConfirmPeaks peaks (waiting for confirmation)');
      }
    } else {
      _stepCount++;
      _addLog(peakTime, peakMag, 'COUNTED',
          'Step #$_stepCount, dt=${dt.toStringAsFixed(2)}s');
    }
  }

  void _addLog(DateTime t, double mag, String decision, String reason) {
    _log.insert(0, _PeakEvent(t, mag, decision, reason));
    if (_log.length > _logSize) _log.removeLast();
  }

  Color _decisionColor(String decision) {
    if (decision.contains('COUNTED') || decision.contains('CONFIRMED')) {
      return Colors.green;
    }
    if (decision.contains('IGNORED') || decision.contains('TIMEOUT')) {
      return Colors.red;
    }
    if (decision.contains('PENDING')) return Colors.orange;
    return Colors.grey;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Test 2: Step Detection'),
        backgroundColor: Colors.green,
      ),
      body: Column(
        children: [
          // Status bar
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.blueGrey.withValues(alpha: 0.1),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _statBox('Steps', '$_stepCount', Colors.green),
                    _statBox('Peaks', '$_totalPeaks', Colors.blue),
                    _statBox('Ignored', '$_ignoredPeaks', Colors.red),
                    _statBox(
                        'Walking',
                        _isWalking ? 'YES' : 'NO',
                        _isWalking ? Colors.green : Colors.grey),
                  ],
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: (_currentMag / 5.0).clamp(0.0, 1.0),
                  backgroundColor: Colors.grey.shade300,
                  valueColor: AlwaysStoppedAnimation(
                    _currentMag > _stepThreshold ? Colors.red : Colors.green,
                  ),
                ),
                Text(
                  'Current: ${_currentMag.toStringAsFixed(2)} m/s² '
                  '(threshold: $_stepThreshold)',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),

          // Tunables
          ExpansionTile(
            title: const Text('⚙️ Tunable Parameters',
                style: TextStyle(fontSize: 14)),
            children: [
              _slider('Step Threshold (m/s²)', _stepThreshold, 0.5, 4.0,
                  (v) => setState(() => _stepThreshold = v)),
              _slider(
                  'Min Cadence (s)',
                  _stepMinInterval,
                  0.1,
                  1.0,
                  (v) => setState(() => _stepMinInterval = v)),
              _slider(
                  'Max Cadence (s)',
                  _stepMaxInterval,
                  0.5,
                  3.0,
                  (v) => setState(() => _stepMaxInterval = v)),
              _slider(
                  'Confirm Peaks',
                  _walkConfirmPeaks.toDouble(),
                  1,
                  5,
                  (v) => setState(() => _walkConfirmPeaks = v.toInt()),
                  isInt: true),
            ],
          ),

          // Control buttons
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _running ? null : _start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('START'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _running ? _stop : null,
                    icon: const Icon(Icons.stop),
                    label: const Text('STOP'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Log
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Log (newest first):',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _log.length,
              itemBuilder: (_, i) {
                final e = _log[i];
                final timeStr =
                    '${e.time.minute.toString().padLeft(2, '0')}:${e.time.second.toString().padLeft(2, '0')}.${(e.time.millisecond ~/ 100)}';
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _decisionColor(e.decision).withValues(alpha: 0.1),
                    border: Border(
                        left: BorderSide(
                            color: _decisionColor(e.decision), width: 4)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(timeStr,
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 11)),
                          const SizedBox(width: 8),
                          Text(e.decision,
                              style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: _decisionColor(e.decision),
                                  fontSize: 12)),
                          const Spacer(),
                          if (e.magnitude > 0)
                            Text('${e.magnitude.toStringAsFixed(2)} m/s²',
                                style: const TextStyle(fontSize: 11)),
                        ],
                      ),
                      Text(e.reason,
                          style:
                              const TextStyle(fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _statBox(String label, String value, Color color) => Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 11)),
          Text(value,
              style: TextStyle(
                  fontSize: 22, color: color, fontWeight: FontWeight.bold)),
        ],
      );

  Widget _slider(String label, double value, double min, double max,
      ValueChanged<double> onChanged,
      {bool isInt = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          SizedBox(
              width: 140,
              child: Text(label, style: const TextStyle(fontSize: 12))),
          Expanded(
            child: Slider(
              value: value,
              min: min,
              max: max,
              divisions: isInt ? (max - min).toInt() : 30,
              label: isInt
                  ? value.toInt().toString()
                  : value.toStringAsFixed(2),
              onChanged: onChanged,
            ),
          ),
          SizedBox(
              width: 50,
              child: Text(
                isInt ? value.toInt().toString() : value.toStringAsFixed(2),
                style: const TextStyle(
                    fontFamily: 'monospace', fontWeight: FontWeight.bold),
              )),
        ],
      ),
    );
  }
}
