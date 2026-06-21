// screens/diagnostics/test_4_localization_repeat.dart
//
// اختبار #4: Localization Repeatability
//
// الهدف:
//   - نشخّص مشكلة "الموقع علقان على القديم"
//   - نشوف بالضبط: هل المشكلة في WiFi (cache) أو GNN (stuck) أو SmartDecider (sticky)?
//
// كيف يشتغل:
//   - يعمل scan + localize كل 5 ثوان لمدة دقيقة
//   - يعرض جدول: كل scan → الـ BSSIDs raw + الـ prediction
//   - يلوّن الـ predictions المتطابقة بنفس اللون
//   - يعرض raw_zone (قبل SmartDecider) و location (بعد SmartDecider)
//
// التشخيص:
//   - لو raw_zone متطابق دائماً → المشكلة في WiFi scan (cache) أو GNN
//   - لو raw_zone مختلف لكن location متطابق → SmartDecider sticky
//   - لو نفس الـ BSSIDs بس raw_zone مختلف → السلوك الصحيح

import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../widgets/common/app_header.dart';
import 'package:wifi_scan/wifi_scan.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../config/app_constants.dart';

class _LocResult {
  final int index;
  final DateTime time;
  final int bssidCount;
  final int rssiSum;
  final String rawZone;
  final String location;
  final double confidence;
  final int floor;
  final double x;
  final double y;
  final bool smoothed;
  _LocResult({
    required this.index,
    required this.time,
    required this.bssidCount,
    required this.rssiSum,
    required this.rawZone,
    required this.location,
    required this.confidence,
    required this.floor,
    required this.x,
    required this.y,
    required this.smoothed,
  });
}

class Test4LocalizationRepeatScreen extends StatefulWidget {
  const Test4LocalizationRepeatScreen({super.key});

  @override
  State<Test4LocalizationRepeatScreen> createState() =>
      _Test4LocalizationRepeatScreenState();
}

class _Test4LocalizationRepeatScreenState
    extends State<Test4LocalizationRepeatScreen> {
  final _dio = Dio(BaseOptions(
    baseUrl: AppConstants.baseUrl,
    connectTimeout: const Duration(seconds: AppConstants.connectTimeout),
    receiveTimeout: const Duration(seconds: AppConstants.receiveTimeout),
  ));

  Timer? _timer;
  bool _running = false;
  String _status = 'Idle';
  int _idx = 0;
  String _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
  final List<_LocResult> _results = [];

  int _intervalSec = 5;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final loc = await Permission.locationWhenInUse.request();
    if (!loc.isGranted) {
      setState(() => _status = '❌ Location denied');
      return;
    }
    _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
    try {
      await _dio
          .post('/reset_session', queryParameters: {'session_id': _sessionId});
    } catch (_) {}

    setState(() {
      _running = true;
      _results.clear();
      _idx = 0;
      _status = 'Started session $_sessionId';
    });

    await _doScan();
    _timer = Timer.periodic(Duration(seconds: _intervalSec), (_) async {
      if (!_running) return;
      await _doScan();
    });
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
    _idx++;
    setState(() => _status = 'Scan #$_idx...');
    try {
      // WiFi scan
      try {
        final canScan = await WiFiScan.instance.canStartScan();
        if (canScan == CanStartScan.yes) {
          await WiFiScan.instance.startScan();
        }
        await Future.delayed(const Duration(milliseconds: 2500));
      } catch (_) {}

      final results = await WiFiScan.instance.getScannedResults();
      final map = <String, double>{};
      for (final r in results) {
        final bssid = r.bssid.toLowerCase().trim();
        if (!map.containsKey(bssid) || r.level > map[bssid]!) {
          map[bssid] = r.level.toDouble();
        }
      }
      if (map.isEmpty) {
        setState(() => _status = '⚠️ No BSSIDs in scan #$_idx');
        return;
      }

      // Localize
      final response = await _dio.post('/localize_bssid', data: {
        'bssid_readings': map,
        'session_id': _sessionId,
      });
      final j = response.data as Map<String, dynamic>;

      final r = _LocResult(
        index: _idx,
        time: DateTime.now(),
        bssidCount: map.length,
        rssiSum: map.values.fold<double>(0, (s, v) => s + v).round(),
        rawZone: (j['raw_zone'] ?? '?').toString(),
        location: (j['location'] ?? '?').toString(),
        confidence: ((j['gnn_confidence'] as num?) ?? 0).toDouble(),
        floor: (j['floor'] as num?)?.toInt() ?? 0,
        x: ((j['x'] as num?) ?? 0).toDouble(),
        y: ((j['y'] as num?) ?? 0).toDouble(),
        smoothed: j['smoothed'] as bool? ?? false,
      );

      setState(() {
        _results.insert(0, r);
        if (_results.length > 25) _results.removeLast();
        _status =
            '✓ #$_idx: ${r.location} (${r.confidence.toStringAsFixed(2)})';
      });
    } catch (e) {
      setState(() => _status = '❌ Error: ${e.toString().split("\n").first}');
    }
  }

  Color _colorForLocation(String loc) {
    // Hash-based color so identical locations share a color
    final hash = loc.hashCode.abs();
    final palette = [
      Colors.red,
      Colors.blue,
      Colors.green,
      Colors.orange,
      Colors.purple,
      Colors.teal,
      Colors.pink,
      Colors.amber,
      Colors.indigo,
      Colors.cyan,
    ];
    return palette[hash % palette.length];
  }

  String _verdict() {
    if (_results.length < 3) return 'Need more scans to diagnose';

    final rawZones = _results.map((r) => r.rawZone).toSet();
    final locations = _results.map((r) => r.location).toSet();
    final rssiSums = _results.map((r) => r.rssiSum).toSet();
    final bssidCounts = _results.map((r) => r.bssidCount).toSet();

    // Case 1: WiFi scans are identical → Android cache problem
    if (rssiSums.length == 1 && bssidCounts.length == 1) {
      return '🔴 WiFi CACHED — Android throttling. RSSI sum identical in all scans.';
    }

    // Case 2: WiFi scans differ but raw_zone is the same → GNN stuck
    if (rssiSums.length > 1 && rawZones.length == 1) {
      return '🟠 GNN STUCK — WiFi values change but raw_zone identical.';
    }

    // Case 3: raw_zone changes but location doesn't → SmartDecider sticky
    if (rawZones.length > 1 && locations.length == 1) {
      return '🟡 SmartDecider STICKY — raw_zone varies, but smoothed location identical.';
    }

    // Case 4: Healthy variation
    return '🟢 HEALTHY — Predictions vary normally.';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 4: Localization Repeat', showBackButton: true),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.deepOrange.withValues(alpha: 0.08),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(_status,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_verdict(),
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                const Text('Interval: '),
                Expanded(
                  child: Slider(
                    value: _intervalSec.toDouble(),
                    min: 3,
                    max: 30,
                    divisions: 27,
                    label: '${_intervalSec}s',
                    onChanged: _running
                        ? null
                        : (v) => setState(() => _intervalSec = v.toInt()),
                  ),
                ),
                Text('${_intervalSec}s',
                    style: const TextStyle(fontFamily: 'monospace')),
              ],
            ),
          ),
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
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _results.length,
              itemBuilder: (_, i) {
                final r = _results[i];
                final rawColor = _colorForLocation(r.rawZone);
                final locColor = _colorForLocation(r.location);
                final timeStr =
                    '${r.time.minute.toString().padLeft(2, '0')}:${r.time.second.toString().padLeft(2, '0')}';
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.grey.shade300),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('#${r.index} @ $timeStr',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                          const Spacer(),
                          Text('F${r.floor}',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.grey)),
                          const SizedBox(width: 8),
                          Text('${(r.confidence * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(fontSize: 11)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                                color: rawColor, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 4),
                          const Text('raw: ',
                              style:
                                  TextStyle(fontSize: 11, color: Colors.grey)),
                          Text(r.rawZone,
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 12)),
                        ],
                      ),
                      Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                                color: locColor, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 4),
                          const Text('out: ',
                              style:
                                  TextStyle(fontSize: 11, color: Colors.grey)),
                          Text(r.location,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: r.smoothed
                                    ? Colors.blue.shade700
                                    : Colors.black,
                              )),
                          if (r.smoothed)
                            const Padding(
                              padding: EdgeInsets.only(left: 4),
                              child:
                                  Text('🛡️', style: TextStyle(fontSize: 11)),
                            ),
                        ],
                      ),
                      Text(
                        '(${r.x.toStringAsFixed(1)}, ${r.y.toStringAsFixed(1)}) | '
                        '${r.bssidCount} BSSIDs, RSSI sum: ${r.rssiSum}',
                        style:
                            const TextStyle(fontSize: 11, color: Colors.grey),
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
}
