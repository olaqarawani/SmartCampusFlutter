// screens/diagnostics/test_6_wifi_cache_period.dart
//
// اختبار #6: متى الـ WiFi Cache يتجدد؟
//
// الهدف:
//   - نقيس بالضبط كل قديش بترجع scan جديدة
//   - نتعرّف على pattern الـ Android throttling في الجهاز
//
// كيف يشتغل:
//   1. يعمل scan كل ثانية واحدة (interval ثابت)
//   2. يسجل الـ signature لكل scan
//   3. لما تظهر scan جديدة (signature مختلف عن السابق):
//      → يسجل: كم ثانية مرت منذ آخر scan جديدة؟
//   4. يحسب: avg refresh period
//
// النتيجة المتوقعة:
//   - Android 9+: refresh كل 30 ثانية (4 scans / 2 min)
//   - بعض OEMs: refresh كل دقيقة أو أكثر

import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:wifi_scan/wifi_scan.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../widgets/common/app_header.dart';

class _FreshScanEvent {
  final int scanIndex;
  final DateTime time;
  final double secondsSincePrev;
  final int bssidCount;
  final int rssiSum;
  _FreshScanEvent(this.scanIndex, this.time, this.secondsSincePrev,
      this.bssidCount, this.rssiSum);
}

class Test6WifiCachePeriodScreen extends StatefulWidget {
  const Test6WifiCachePeriodScreen({super.key});

  @override
  State<Test6WifiCachePeriodScreen> createState() =>
      _Test6WifiCachePeriodScreenState();
}

class _Test6WifiCachePeriodScreenState
    extends State<Test6WifiCachePeriodScreen> {
  Timer? _timer;
  bool _running = false;
  String _status = 'Idle';

  int _scanIndex = 0;
  String? _lastSignature;
  DateTime? _lastFreshTime;
  DateTime? _startTime;

  final List<_FreshScanEvent> _freshEvents = [];

  // Stats
  int _totalScans = 0;
  int _totalFresh = 0;
  int _totalStale = 0;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    if (kIsWeb) {
      _startWebSimulation();
      return;
    }

    final loc = await Permission.locationWhenInUse.request();
    if (!loc.isGranted) {
      setState(() => _status = '❌ Location denied');
      return;
    }

    setState(() {
      _running = true;
      _scanIndex = 0;
      _lastSignature = null;
      _lastFreshTime = null;
      _startTime = DateTime.now();
      _freshEvents.clear();
      _totalScans = 0;
      _totalFresh = 0;
      _totalStale = 0;
      _status = 'Scanning every 1s...';
    });

    await _doScan();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) async {
      if (!_running) return;
      await _doScan();
    });
  }

  void _startWebSimulation() {
    setState(() {
      _running = true;
      _scanIndex = 0;
      _lastSignature = null;
      _lastFreshTime = null;
      _startTime = DateTime.now();
      _freshEvents.clear();
      _totalScans = 0;
      _totalFresh = 0;
      _totalStale = 0;
      _status = 'Chrome simulation: scanning every 1s...';
    });

    _doWebSimulationScan();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_running) return;
      _doWebSimulationScan();
    });
  }

  void _doWebSimulationScan() {
    _scanIndex++;
    _totalScans++;

    final now = DateTime.now();
    final isFresh = _scanIndex == 1 || _scanIndex % 8 == 0;

    if (isFresh) {
      _totalFresh++;
      final secondsSincePrev = _lastFreshTime == null
          ? 0.0
          : now.difference(_lastFreshTime!).inMilliseconds / 1000.0;
      final bssidCount = 18 + (_scanIndex % 5);
      final rssiSum = -1150 - (_scanIndex * 7);
      _freshEvents.insert(
        0,
        _FreshScanEvent(
          _scanIndex,
          now,
          secondsSincePrev,
          bssidCount,
          rssiSum,
        ),
      );
      if (_freshEvents.length > 30) _freshEvents.removeLast();
      _lastFreshTime = now;
      _lastSignature = '$bssidCount|$rssiSum|web-sim-$_scanIndex';
      setState(() => _status =
          'Chrome simulation: fresh scan #$_scanIndex after ${secondsSincePrev.toStringAsFixed(1)}s');
    } else {
      _totalStale++;
      setState(() => _status = 'Chrome simulation: scan #$_scanIndex stale');
    }
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    setState(() {
      _running = false;
      _status = 'Stopped';
    });
  }

  Future<void> _doScan() async {
    _scanIndex++;
    _totalScans++;
    setState(() => _status = 'Scan #$_scanIndex...');

    try {
      final canScan = await WiFiScan.instance.canStartScan();
      if (canScan == CanStartScan.yes) {
        await WiFiScan.instance.startScan();
      }
      await Future.delayed(const Duration(milliseconds: 800));
    } catch (_) {}

    final canGet = await WiFiScan.instance.canGetScannedResults();
    if (canGet != CanGetScannedResults.yes) {
      setState(() => _status = '⚠️ canGet=$canGet');
      return;
    }

    final results = await WiFiScan.instance.getScannedResults();
    final map = <String, int>{};
    for (final r in results) {
      final bssid = r.bssid.toLowerCase().trim();
      if (!map.containsKey(bssid) || r.level > map[bssid]!) {
        map[bssid] = r.level;
      }
    }

    final rssiSum = map.values.fold<int>(0, (s, v) => s + v);
    final entries = map.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top5 = entries.take(5).map((e) => e.key).toList()..sort();
    final signature = '${map.length}|$rssiSum|${top5.join(",")}';

    final now = DateTime.now();
    final isFresh = _lastSignature != signature;

    if (isFresh) {
      _totalFresh++;
      final secondsSincePrev = _lastFreshTime == null
          ? 0.0
          : now.difference(_lastFreshTime!).inMilliseconds / 1000.0;
      _freshEvents.insert(
          0,
          _FreshScanEvent(
              _scanIndex, now, secondsSincePrev, map.length, rssiSum));
      if (_freshEvents.length > 30) _freshEvents.removeLast();
      _lastFreshTime = now;
      setState(() => _status =
          '🟢 FRESH scan #$_scanIndex! (was stale for ${secondsSincePrev.toStringAsFixed(1)}s)');
    } else {
      _totalStale++;
      setState(() => _status = '⚪ Scan #$_scanIndex stale');
    }

    _lastSignature = signature;
  }

  double get _avgRefreshPeriod {
    if (_freshEvents.length < 2) return 0;
    // Skip first event (it's always 0)
    final periods =
        _freshEvents.where((e) => e.secondsSincePrev > 0.5).toList();
    if (periods.isEmpty) return 0;
    return periods.map((e) => e.secondsSincePrev).reduce((a, b) => a + b) /
        periods.length;
  }

  double get _minRefreshPeriod {
    if (_freshEvents.length < 2) return 0;
    final periods = _freshEvents
        .where((e) => e.secondsSincePrev > 0.5)
        .map((e) => e.secondsSincePrev)
        .toList();
    if (periods.isEmpty) return 0;
    return periods.reduce((a, b) => a < b ? a : b);
  }

  double get _maxRefreshPeriod {
    if (_freshEvents.length < 2) return 0;
    final periods = _freshEvents
        .where((e) => e.secondsSincePrev > 0.5)
        .map((e) => e.secondsSincePrev)
        .toList();
    if (periods.isEmpty) return 0;
    return periods.reduce((a, b) => a > b ? a : b);
  }

  String _verdict() {
    if (_freshEvents.length < 3) return 'Need more fresh scans to diagnose';

    final avg = _avgRefreshPeriod;
    if (avg < 5) {
      return '🟢 EXCELLENT — fresh data every ${avg.toStringAsFixed(1)}s';
    }
    if (avg < 15) {
      return '🟢 GOOD — fresh data every ${avg.toStringAsFixed(1)}s';
    }
    if (avg < 35) {
      return '🟡 ANDROID THROTTLING — fresh data every ${avg.toStringAsFixed(0)}s '
          '(typical for Android 9+)';
    }
    return '🔴 HEAVY THROTTLING — only fresh data every ${avg.toStringAsFixed(0)}s. '
        'الجهاز يطبّق قيود صارمة. لازم تستخدمي scan interval ≥ ${(avg + 5).toStringAsFixed(0)}s';
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = _startTime == null
        ? 0
        : DateTime.now().difference(_startTime!).inSeconds;

    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 6: WiFi Cache Period', showBackButton: true),
      body: Column(
        children: [
          // Header
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.cyan.withValues(alpha: 0.1),
            child: Column(
              children: [
                Text(_status,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_verdict(),
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),

          // Stats
          Container(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _statBox('Total', '$_totalScans', Colors.blue),
                    _statBox('Fresh', '$_totalFresh', Colors.green),
                    _statBox('Stale', '$_totalStale', Colors.red),
                    _statBox('Elapsed', '${elapsed}s', Colors.grey),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    children: [
                      const Text('Refresh Period (between fresh scans)',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          _miniStatBox('Min', _minRefreshPeriod),
                          _miniStatBox('Avg', _avgRefreshPeriod),
                          _miniStatBox('Max', _maxRefreshPeriod),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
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

          const Divider(),

          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('Fresh Scans Timeline (newest first):',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _freshEvents.length,
              itemBuilder: (_, i) {
                final e = _freshEvents[i];
                final timeStr =
                    '${e.time.minute.toString().padLeft(2, '0')}:${e.time.second.toString().padLeft(2, '0')}';
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.green.withValues(alpha: 0.08),
                    border: const Border(
                        left: BorderSide(color: Colors.green, width: 4)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Row(
                    children: [
                      Text('#${e.scanIndex} @ $timeStr',
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                      const Spacer(),
                      if (e.secondsSincePrev > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.green,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            'after ${e.secondsSincePrev.toStringAsFixed(1)}s',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold),
                          ),
                        ),
                      const SizedBox(width: 8),
                      Text('${e.bssidCount} BSSIDs',
                          style: const TextStyle(fontSize: 11)),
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
                  fontSize: 20, color: color, fontWeight: FontWeight.bold)),
        ],
      );

  Widget _miniStatBox(String label, double value) => Column(
        children: [
          Text(label, style: const TextStyle(fontSize: 11)),
          Text(value > 0 ? '${value.toStringAsFixed(1)}s' : '—',
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        ],
      );
}
