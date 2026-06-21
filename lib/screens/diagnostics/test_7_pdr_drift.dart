// screens/diagnostics/test_7_pdr_drift.dart
//
// اختبار #7: PDR Drift عبر الوقت/المسافة
//
// الهدف:
//   - نقيس كم PDR ينحرف عن المسار الحقيقي
//   - نعرف متى يصير الـ drift خطير (يحتاج تصحيح WiFi)
//
// كيف يشتغل:
//   1. تختار نقطة بداية (مثلاً تقفي عند زاوية معروفة)
//   2. اضغطي START
//   3. تمشي مسافة معروفة (مثلاً 10m في خط مستقيم)
//   4. تضغطي WAYPOINT لما توصلي لنقطة معروفة
//   5. التطبيق يحسب: PDR distance vs real distance → الـ error
//
// النتيجة:
//   - نعرف الـ error rate (مثلاً 12% drift كل 10m)
//   - نعرف متى لازم WiFi correction يحصل

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../../widgets/common/app_header.dart';

class _Waypoint {
  final int index;
  final DateTime time;
  final int stepsAtWaypoint;
  final double pdrDistanceM;
  final double realDistanceM;
  final double errorM;
  final double errorPct;
  _Waypoint({
    required this.index,
    required this.time,
    required this.stepsAtWaypoint,
    required this.pdrDistanceM,
    required this.realDistanceM,
    required this.errorM,
    required this.errorPct,
  });
}

class Test7PdrDriftScreen extends StatefulWidget {
  const Test7PdrDriftScreen({super.key});

  @override
  State<Test7PdrDriftScreen> createState() => _Test7PdrDriftScreenState();
}

class _Test7PdrDriftScreenState extends State<Test7PdrDriftScreen> {
  // PDR state
  StreamSubscription<UserAccelerometerEvent>? _accelSub;
  bool _running = false;
  int _stepCount = 0;
  DateTime? _startTime;

  // Step detection (same logic as pdr_service.dart)
  final double _stepThreshold = 1.5;
  final double _stepMinInterval = 0.45;
  final double _stepMaxInterval = 1.20;
  final int _walkConfirmPeaks = 3;
  final double _idleTimeoutSec = 2.0;
  bool _wasAbove = false;
  DateTime _lastPeakTime = DateTime.fromMillisecondsSinceEpoch(0);
  int _consecutivePeaks = 0;
  bool _isWalking = false;

  // Configurable step length (production default; adjust the slider to your
  // measured stride, then feed it back via PdrService.calibrateStepLength).
  double _stepLengthM = 0.65;
  double _realDistancePerWaypointM = 5.0;

  // Waypoints
  final List<_Waypoint> _waypoints = [];
  int _waypointIndex = 0;
  int _stepsAtLastWaypoint = 0;

  @override
  void dispose() {
    _accelSub?.cancel();
    super.dispose();
  }

  void _start() {
    setState(() {
      _running = true;
      _stepCount = 0;
      _startTime = DateTime.now();
      _wasAbove = false;
      _consecutivePeaks = 0;
      _isWalking = false;
      _lastPeakTime = DateTime.fromMillisecondsSinceEpoch(0);
      _waypoints.clear();
      _waypointIndex = 0;
      _stepsAtLastWaypoint = 0;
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

  void _markWaypoint() {
    if (!_running) return;
    _waypointIndex++;
    final stepsThisLeg = _stepCount - _stepsAtLastWaypoint;
    final pdrDist = stepsThisLeg * _stepLengthM;
    final realDist = _realDistancePerWaypointM;
    final errorM = (pdrDist - realDist).abs();
    final errorPct = realDist > 0 ? (errorM / realDist) * 100 : 0.0;

    setState(() {
      _waypoints.insert(
          0,
          _Waypoint(
            index: _waypointIndex,
            time: DateTime.now(),
            stepsAtWaypoint: _stepCount,
            pdrDistanceM: pdrDist,
            realDistanceM: realDist,
            errorM: errorM,
            errorPct: errorPct.toDouble(),
          ));
      _stepsAtLastWaypoint = _stepCount;
    });
  }

  void _onAccel(UserAccelerometerEvent e) {
    final mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    final now = DateTime.now();

    final sinceLastPeak = now.difference(_lastPeakTime).inMilliseconds / 1000.0;
    if (_isWalking && sinceLastPeak > _idleTimeoutSec) {
      _isWalking = false;
      _consecutivePeaks = 0;
    }

    if (mag > _stepThreshold && !_wasAbove) {
      _wasAbove = true;
    } else if (mag < _stepThreshold * 0.4 && _wasAbove) {
      _wasAbove = false;
      final dt = _lastPeakTime.millisecondsSinceEpoch == 0
          ? 999.0
          : now.difference(_lastPeakTime).inMilliseconds / 1000.0;
      _lastPeakTime = now;
      final inCadence = dt >= _stepMinInterval && dt <= _stepMaxInterval;

      if (!inCadence) {
        _consecutivePeaks = 1;
      } else {
        _consecutivePeaks++;
        if (!_isWalking) {
          if (_consecutivePeaks >= _walkConfirmPeaks) {
            _isWalking = true;
            _stepCount += _walkConfirmPeaks;
          }
        } else {
          _stepCount++;
        }
        if (mounted) setState(() {});
      }
    }
  }

  double get _currentPdrDistance {
    final stepsThisLeg = _stepCount - _stepsAtLastWaypoint;
    return stepsThisLeg * _stepLengthM;
  }

  double get _avgErrorPct {
    if (_waypoints.isEmpty) return 0;
    return _waypoints.map((w) => w.errorPct).reduce((a, b) => a + b) /
        _waypoints.length;
  }

  String _verdict() {
    if (_waypoints.isEmpty) return 'Take a few waypoints to see results';
    final pct = _avgErrorPct;
    if (pct < 10) {
      return '🟢 EXCELLENT — PDR drift < 10% (rarely needs correction)';
    }
    if (pct < 20) {
      return '🟡 ACCEPTABLE — PDR drift ~${pct.toStringAsFixed(0)}%. '
          'WiFi correction every 10-20m is enough.';
    }
    if (pct < 40) {
      return '🟠 SIGNIFICANT DRIFT — ${pct.toStringAsFixed(0)}%. '
          'WiFi correction needed every 5-10m. Consider adjusting step length.';
    }
    return '🔴 SEVERE DRIFT — ${pct.toStringAsFixed(0)}%. '
        'Step length wildly wrong, or step detection counts wrong. '
        'Recommended step length: ${_suggestStepLength().toStringAsFixed(2)}m';
  }

  /// Suggest a better step length based on observed waypoints.
  double _suggestStepLength() {
    if (_waypoints.isEmpty) return _stepLengthM;
    // Total real distance / total steps
    final totalSteps = _waypoints.fold<int>(
        0,
        (s, w) =>
            s +
            (w.stepsAtWaypoint -
                (_waypoints.length > 1 &&
                        _waypoints.indexOf(w) < _waypoints.length - 1
                    ? _waypoints[_waypoints.indexOf(w) + 1].stepsAtWaypoint
                    : 0)));
    if (totalSteps < 1) return _stepLengthM;
    final totalRealDist = _waypoints.length * _realDistancePerWaypointM;
    return totalRealDist / _stepCount;
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = _startTime == null
        ? 0.0
        : DateTime.now().difference(_startTime!).inMilliseconds / 1000.0;

    return Scaffold(
      appBar: const AppHeader(title: 'Test 7: PDR Drift', showBackButton: true),
      body: Column(
        children: [
          // Verdict
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.brown.withValues(alpha: 0.1),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_verdict(),
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.bold)),
            ),
          ),

          // Live stats
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _statBox('Steps', '$_stepCount', Colors.green),
                _statBox('PDR Dist',
                    '${_currentPdrDistance.toStringAsFixed(1)}m', Colors.blue),
                _statBox('Waypoints', '$_waypointIndex', Colors.orange),
                _statBox('Time', '${elapsed.toStringAsFixed(0)}s', Colors.grey),
              ],
            ),
          ),

          // Avg error
          if (_waypoints.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: _avgErrorPct < 15
                      ? Colors.green.withValues(alpha: 0.1)
                      : _avgErrorPct < 30
                          ? Colors.orange.withValues(alpha: 0.1)
                          : Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    const Text('Avg Drift Error:  ',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    Text('${_avgErrorPct.toStringAsFixed(1)}%',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: _avgErrorPct < 15
                              ? Colors.green
                              : _avgErrorPct < 30
                                  ? Colors.orange
                                  : Colors.red,
                        )),
                  ],
                ),
              ),
            ),

          // Settings
          ExpansionTile(
            title: const Text('⚙️ Settings', style: TextStyle(fontSize: 13)),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    const SizedBox(width: 130, child: Text('Step length (m):')),
                    Expanded(
                      child: Slider(
                        value: _stepLengthM,
                        min: 0.3,
                        max: 1.2,
                        divisions: 18,
                        label: _stepLengthM.toStringAsFixed(2),
                        onChanged: _running
                            ? null
                            : (v) => setState(() => _stepLengthM = v),
                      ),
                    ),
                    Text(_stepLengthM.toStringAsFixed(2),
                        style: const TextStyle(fontFamily: 'monospace')),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    const SizedBox(
                        width: 130, child: Text('Waypoint dist (m):')),
                    Expanded(
                      child: Slider(
                        value: _realDistancePerWaypointM,
                        min: 1,
                        max: 20,
                        divisions: 19,
                        label: _realDistancePerWaypointM.toStringAsFixed(0),
                        onChanged: _running
                            ? null
                            : (v) =>
                                setState(() => _realDistancePerWaypointM = v),
                      ),
                    ),
                    Text('${_realDistancePerWaypointM.toStringAsFixed(0)}m',
                        style: const TextStyle(fontFamily: 'monospace')),
                  ],
                ),
              ),
            ],
          ),

          // Control buttons
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: _running ? null : _start,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('START'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _running ? _markWaypoint : null,
                    icon: const Icon(Icons.location_on),
                    label: Text(
                        'WAYPOINT (+${_realDistancePerWaypointM.toStringAsFixed(0)}m)'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.orange,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _running ? _stop : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.red,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('STOP'),
                  ),
                ),
              ],
            ),
          ),

          // Instructions
          if (_waypoints.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Card(
                color: Color(0xFFFFF3CD),
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('📋 كيفية الاستخدام:',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      SizedBox(height: 6),
                      Text(
                        '1. حدّدي مسافة في الممر (5m مثلاً)\n'
                        '2. علّمي نقطة البداية ونقطة النهاية\n'
                        '3. اضغطي START وقفي على نقطة البداية\n'
                        '4. امشي للنقطة الثانية، اضغطي WAYPOINT\n'
                        '5. كرّري للنقطة الثالثة، الرابعة...\n\n'
                        'هاد يقيس: كم PDR يخطئ كل 5 متر؟',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Waypoint log
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _waypoints.length,
              itemBuilder: (_, i) {
                final w = _waypoints[i];
                final color = w.errorPct < 15
                    ? Colors.green
                    : w.errorPct < 30
                        ? Colors.orange
                        : Colors.red;
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    border: Border(left: BorderSide(color: color, width: 4)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('Waypoint #${w.index}',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${w.errorPct.toStringAsFixed(1)}% error',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'PDR: ${w.pdrDistanceM.toStringAsFixed(2)}m  |  '
                        'Real: ${w.realDistanceM.toStringAsFixed(1)}m  |  '
                        'Δ ${w.errorM.toStringAsFixed(2)}m',
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 12),
                      ),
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
                  fontSize: 18, color: color, fontWeight: FontWeight.bold)),
        ],
      );
}
