// screens/diagnostics/test_8_refresh_cache_behavior.dart
//
// اختبار #8: سلوك الـ Refresh مع الـ Android WiFi Cache
//
// المشكلة اللي نشخصها:
//   - كل ما نعمل refresh، نعمل resetFreshnessGate()
//   - هذا يخلي أول scan بعد الـ refresh دائماً "fresh" حتى لو Android رجّع نفس الـ cache
//   - نتيجة: الـ GNN يشتغل على نفس البيانات لكن يبان إنه نتيجة جديدة
//
// شو يقيسه هذا الـ test:
//   1. هل البيانات الفعلية تغيرت بعد الـ refresh؟ (signature comparison)
//   2. كم BSSID تغير؟ كم ظهر جديد؟ كم اختفى؟
//   3. ما هو متوسط الـ RSSI delta؟
//   4. كم % من الـ refreshes كانت بيانات فعلاً جديدة vs cached؟

import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:wifi_scan/wifi_scan.dart';
import 'package:permission_handler/permission_handler.dart';

class _RefreshEvent {
  final int index;
  final DateTime time;
  final Map<String, double> readings;
  final String signature;
  final bool wasActuallyNew;
  final int bssidCount;
  final int newBssids;
  final int lostBssids;
  final double avgRssiDelta;
  final double secondsSincePrev;

  _RefreshEvent({
    required this.index,
    required this.time,
    required this.readings,
    required this.signature,
    required this.wasActuallyNew,
    required this.bssidCount,
    required this.newBssids,
    required this.lostBssids,
    required this.avgRssiDelta,
    required this.secondsSincePrev,
  });
}

class Test8RefreshCacheBehaviorScreen extends StatefulWidget {
  const Test8RefreshCacheBehaviorScreen({super.key});

  @override
  State<Test8RefreshCacheBehaviorScreen> createState() =>
      _Test8RefreshCacheBehaviorScreenState();
}

class _Test8RefreshCacheBehaviorScreenState
    extends State<Test8RefreshCacheBehaviorScreen> {
  bool _scanning = false;
  String _status = 'اضغط REFRESH لتحاكي زر الريفريش في التطبيق';
  bool _permissionGranted = false;

  // State
  Map<String, double> _lastReadings = {};
  String? _lastSignature;
  DateTime? _lastRefreshTime;
  final List<_RefreshEvent> _events = [];

  // Stats
  int _totalRefreshes = 0;
  int _actuallyNew = 0;
  int _cachedData = 0;

  // Auto-refresh mode
  bool _autoMode = false;
  Timer? _autoTimer;
  int _autoIntervalSec = 5;

  @override
  void initState() {
    super.initState();
    _checkPermission();
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    super.dispose();
  }

  Future<void> _checkPermission() async {
    if (kIsWeb) {
      setState(() => _permissionGranted = true);
      return;
    }
    final status = await Permission.locationWhenInUse.status;
    if (status.isGranted) {
      setState(() => _permissionGranted = true);
    }
  }

  Future<void> _requestAndRefresh() async {
    if (!_permissionGranted) {
      final status = await Permission.locationWhenInUse.request();
      if (!status.isGranted) {
        setState(() => _status = '❌ Location permission denied');
        return;
      }
      setState(() => _permissionGranted = true);
    }
    await _doRefresh();
  }

  // Simulates exactly what refreshCurrentLocationOnce() does:
  // 1. resetFreshnessGate() → clears last signature
  // 2. scan()
  // 3. checkAndUpdateFreshness() → always returns true for first scan after reset
  // 4. localize...
  Future<void> _doRefresh() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _status = 'Scanning...';
    });

    try {
      // Step 1: Simulate resetFreshnessGate()
      // (We track this ourselves here for diagnosis)
      final prevSignature = _lastSignature;
      final prevReadings = Map<String, double>.from(_lastReadings);
      final now = DateTime.now();
      final secondsSincePrev = _lastRefreshTime == null
          ? 0.0
          : now.difference(_lastRefreshTime!).inMilliseconds / 1000.0;

      // Step 2: Do the WiFi scan
      Map<String, double> readings;

      if (kIsWeb) {
        readings = _simulateWebScan(secondsSincePrev);
      } else {
        readings = await _realScan();
      }

      if (readings.isEmpty) {
        setState(() {
          _scanning = false;
          _status = '⚠️ No WiFi networks found';
        });
        return;
      }

      // Step 3: Compute signature (same algorithm as WifiLocalizationService)
      final sorted = readings.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final newSignature = sorted
          .take(10)
          .map((e) => '${e.key}:${(e.value / 2).round() * 2}')
          .join(',');

      // Step 4: Was data actually different from BEFORE the reset?
      // (This is the key question: resetFreshnessGate bypasses this check)
      final wasActuallyNew = prevSignature == null || newSignature != prevSignature;

      // Step 5: Compute delta stats
      int newBssids = 0;
      int lostBssids = 0;
      double totalRssiDelta = 0;
      int commonCount = 0;

      for (final bssid in readings.keys) {
        if (!prevReadings.containsKey(bssid)) {
          newBssids++;
        } else {
          totalRssiDelta += (readings[bssid]! - prevReadings[bssid]!).abs();
          commonCount++;
        }
      }
      for (final bssid in prevReadings.keys) {
        if (!readings.containsKey(bssid)) lostBssids++;
      }
      final avgRssiDelta = commonCount > 0 ? totalRssiDelta / commonCount : 0.0;

      // Update state
      _lastReadings = readings;
      _lastSignature = newSignature;
      _lastRefreshTime = now;
      _totalRefreshes++;

      if (wasActuallyNew) {
        _actuallyNew++;
      } else {
        _cachedData++;
      }

      final event = _RefreshEvent(
        index: _totalRefreshes,
        time: now,
        readings: readings,
        signature: newSignature,
        wasActuallyNew: wasActuallyNew,
        bssidCount: readings.length,
        newBssids: newBssids,
        lostBssids: lostBssids,
        avgRssiDelta: avgRssiDelta,
        secondsSincePrev: secondsSincePrev,
      );

      setState(() {
        _events.insert(0, event);
        if (_events.length > 50) _events.removeLast();
        _scanning = false;
        _status = wasActuallyNew
            ? '🟢 #$_totalRefreshes: بيانات فعلاً جديدة! (${readings.length} BSSIDs)'
            : '🟡 #$_totalRefreshes: بيانات محفوظة (Cached) — ${avgRssiDelta.toStringAsFixed(1)} dBm avg delta';
      });
    } catch (e) {
      setState(() {
        _scanning = false;
        _status = '❌ Error: $e';
      });
    }
  }

  Future<Map<String, double>> _realScan() async {
    final canScan = await WiFiScan.instance.canStartScan();
    if (canScan == CanStartScan.yes) {
      await WiFiScan.instance.startScan();
      await Future.delayed(const Duration(milliseconds: 1500));
    } else {
      await Future.delayed(const Duration(milliseconds: 300));
    }

    final canGet = await WiFiScan.instance.canGetScannedResults();
    if (canGet != CanGetScannedResults.yes) {
      throw Exception('canGet=$canGet');
    }

    final results = await WiFiScan.instance.getScannedResults();
    final map = <String, double>{};
    for (final r in results) {
      final bssid = r.bssid.toLowerCase().trim();
      if (!map.containsKey(bssid) || r.level > map[bssid]!) {
        map[bssid] = r.level.toDouble();
      }
    }
    return map;
  }

  Map<String, double> _simulateWebScan(double secondsSincePrev) {
    // Simulate Android cache behavior: new data only every ~30s
    final isTrulyNew = _lastReadings.isEmpty || secondsSincePrev > 28;
    final base = <String, double>{
      'aa:bb:cc:dd:ee:01': -55.0,
      'aa:bb:cc:dd:ee:02': -62.0,
      'aa:bb:cc:dd:ee:03': -70.0,
      'aa:bb:cc:dd:ee:04': -75.0,
      'aa:bb:cc:dd:ee:05': -80.0,
    };

    if (isTrulyNew) {
      // Simulate new scan: slight RSSI variation
      final rng = Random();
      return base.map((k, v) => MapEntry(k, v + (rng.nextDouble() - 0.5) * 4));
    } else {
      // Return exact same cached results
      return Map.from(_lastReadings.isEmpty ? base : _lastReadings);
    }
  }

  void _toggleAutoMode() {
    if (_autoMode) {
      _autoTimer?.cancel();
      _autoTimer = null;
      setState(() => _autoMode = false);
    } else {
      setState(() => _autoMode = true);
      _doRefresh();
      _autoTimer = Timer.periodic(
        Duration(seconds: _autoIntervalSec),
        (_) => _doRefresh(),
      );
    }
  }

  String _verdict() {
    if (_totalRefreshes < 3) return 'اعمل 5+ refreshes لترى التشخيص';
    final newPct = _totalRefreshes > 0
        ? (_actuallyNew / _totalRefreshes * 100).toStringAsFixed(0)
        : '0';
    final cachedPct = _totalRefreshes > 0
        ? (_cachedData / _totalRefreshes * 100).toStringAsFixed(0)
        : '0';

    if (_cachedData == 0) {
      return '🟢 كل الـ refreshes أعطت بيانات جديدة فعلاً — Android لا يطبّق throttling هنا';
    }
    if (_actuallyNew == 0) {
      return '🔴 كل الـ refreshes أعطت cached data!\n'
          'المشكلة: resetFreshnessGate() يخدع السستم ويقبل نفس البيانات المحفوظة.\n'
          'الحل: لا تعمل reset قبل كل refresh — اسمح للـ gate يعمل بشكل طبيعي.';
    }
    return '🟡 $newPct% جديد / $cachedPct% cached\n'
        'الـ Android throttling يؤثر على النتائج.\n'
        'كل refresh يبدو "جديد" للسستم لكن $_cachedData مرة كانت فعلياً cached.';
  }

  Color _verdictColor() {
    if (_totalRefreshes < 3) return Colors.grey;
    if (_cachedData == 0) return Colors.green;
    if (_actuallyNew == 0) return Colors.red;
    return Colors.orange;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Test 8: Refresh vs Cache'),
        backgroundColor: Colors.indigo,
      ),
      body: Column(
        children: [
          // Verdict
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.indigo.withValues(alpha: 0.08),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _verdictColor().withValues(alpha: 0.12),
                    border: Border.all(color: _verdictColor(), width: 2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _verdict(),
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _verdictColor().withValues(alpha: 1.0)),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _status,
                  style: const TextStyle(fontSize: 12),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),

          // Stats row
          Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _statBox('Refreshes', '$_totalRefreshes', Colors.blue),
                _statBox('New Data', '$_actuallyNew', Colors.green),
                _statBox('Cached', '$_cachedData', Colors.orange),
                _statBox(
                  'Cache%',
                  _totalRefreshes > 0
                      ? '${(_cachedData / _totalRefreshes * 100).toStringAsFixed(0)}%'
                      : '—',
                  Colors.red,
                ),
              ],
            ),
          ),

          // Controls
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: (_scanning || _autoMode)
                            ? null
                            : _requestAndRefresh,
                        icon: _scanning
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white))
                            : const Icon(Icons.refresh),
                        label: const Text('REFRESH NOW'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.indigo,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _scanning ? null : _toggleAutoMode,
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              _autoMode ? Colors.red : Colors.green,
                          foregroundColor: Colors.white,
                        ),
                        child: Text(_autoMode
                            ? 'STOP AUTO'
                            : 'AUTO\n(${_autoIntervalSec}s)'),
                      ),
                    ),
                  ],
                ),
                if (!_autoMode)
                  Row(
                    children: [
                      const SizedBox(
                          width: 110, child: Text('Auto interval:', style: TextStyle(fontSize: 12))),
                      Expanded(
                        child: Slider(
                          value: _autoIntervalSec.toDouble(),
                          min: 2,
                          max: 30,
                          divisions: 28,
                          label: '${_autoIntervalSec}s',
                          onChanged: (v) =>
                              setState(() => _autoIntervalSec = v.round()),
                        ),
                      ),
                      Text('${_autoIntervalSec}s',
                          style: const TextStyle(
                              fontFamily: 'monospace', fontSize: 12)),
                    ],
                  ),
              ],
            ),
          ),

          const Divider(),

          // Explanation card
          if (_events.isEmpty)
            const Padding(
              padding: EdgeInsets.all(12),
              child: Card(
                color: Color(0xFFFFF3CD),
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '📋 شو نبحث عنه:',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      SizedBox(height: 6),
                      Text(
                        '• السستم يعمل resetFreshnessGate() قبل كل refresh\n'
                        '• هذا يخلي أول scan بعد الـ refresh "مقبول" دائماً\n'
                        '• لكن Android ممكن يرجع cached scan من 30+ ثانية مضت\n\n'
                        'الـ test هذا يكشف:\n'
                        'هل البيانات الفعلية تغيرت؟ أم إن السستم خُدع؟\n\n'
                        'اضغط REFRESH عدة مرات بسرعة → لازم ترى CACHED',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Timeline
          if (_events.isNotEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Refresh History (newest first):',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 13),
                ),
              ),
            ),

          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _events.length,
              itemBuilder: (_, i) {
                final e = _events[i];
                final color =
                    e.wasActuallyNew ? Colors.green : Colors.orange;
                final timeStr =
                    '${e.time.hour.toString().padLeft(2, '0')}:'
                    '${e.time.minute.toString().padLeft(2, '0')}:'
                    '${e.time.second.toString().padLeft(2, '0')}';

                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    border:
                        Border(left: BorderSide(color: color, width: 4)),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            '#${e.index} @ $timeStr',
                            style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: color,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              e.wasActuallyNew ? 'NEW DATA' : 'CACHED',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                          const Spacer(),
                          if (e.secondsSincePrev > 0)
                            Text(
                              '+${e.secondsSincePrev.toStringAsFixed(1)}s',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.grey),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${e.bssidCount} BSSIDs  '
                        '│  +${e.newBssids} new  '
                        '│  -${e.lostBssids} lost  '
                        '│  Δ${e.avgRssiDelta.toStringAsFixed(1)} dBm avg',
                        style: const TextStyle(
                            fontFamily: 'monospace', fontSize: 11),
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
          Text(label,
              style: const TextStyle(fontSize: 10, color: Colors.grey)),
          Text(value,
              style: TextStyle(
                  fontSize: 18,
                  color: color,
                  fontWeight: FontWeight.bold)),
        ],
      );
}
