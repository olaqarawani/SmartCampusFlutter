// screens/diagnostics/test_3_wifi_scan.dart
//
// اختبار #3: WiFi Scanning + Stale Detection
//
// الهدف:
//   - نتأكد إن الـ WiFi scan فعلاً يرجع بيانات جديدة كل مرة
//   - نشوف Android scan throttling مباشرة
//   - نقيس الفرق بين الـ scans (signature هل متطابق؟)
//
// كيف تستخدمي:
//   1. اضغطي SCAN — يعمل scan كل 3 ثوان لمدة دقيقة
//   2. شوفي عمود "Signature": لو نفس الـ signature ظهر مرتين → stale!
//   3. تنقّلي مكان جديد بين الـ scans → لازم الـ signature يتغير

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:wifi_scan/wifi_scan.dart';
import 'package:permission_handler/permission_handler.dart';

class _ScanRecord {
  final int index;
  final DateTime time;
  final int bssidCount;
  final int rssiSum;
  final String signature;
  final bool isStale;
  final bool canStartScanWasYes;
  final List<String> top5Bssids;
  _ScanRecord({
    required this.index,
    required this.time,
    required this.bssidCount,
    required this.rssiSum,
    required this.signature,
    required this.isStale,
    required this.canStartScanWasYes,
    required this.top5Bssids,
  });
}

class Test3WifiScanScreen extends StatefulWidget {
  const Test3WifiScanScreen({super.key});

  @override
  State<Test3WifiScanScreen> createState() => _Test3WifiScanScreenState();
}

class _Test3WifiScanScreenState extends State<Test3WifiScanScreen> {
  Timer? _scanTimer;
  bool _scanning = false;
  String _status = 'Idle';
  String? _lastSignature;
  int _scanIndex = 0;
  final List<_ScanRecord> _records = [];

  // Tunables
  int _intervalSec = 5;

  @override
  void dispose() {
    _scanTimer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    final loc = await Permission.locationWhenInUse.request();
    if (!loc.isGranted) {
      setState(() => _status = '❌ Location permission denied');
      return;
    }

    setState(() {
      _scanning = true;
      _records.clear();
      _scanIndex = 0;
      _lastSignature = null;
      _status = 'Starting scan loop...';
    });

    await _doScan();
    _scanTimer = Timer.periodic(Duration(seconds: _intervalSec), (_) async {
      if (!_scanning) return;
      await _doScan();
    });
  }

  void _stop() {
    _scanTimer?.cancel();
    _scanTimer = null;
    setState(() {
      _scanning = false;
      _status = 'Stopped';
    });
  }

  Future<void> _doScan() async {
    _scanIndex++;
    setState(() => _status = 'Scanning #$_scanIndex...');

    bool canScanWasYes = false;
    try {
      final canScan = await WiFiScan.instance.canStartScan();
      canScanWasYes = canScan == CanStartScan.yes;
      if (canScanWasYes) {
        await WiFiScan.instance.startScan();
      }
      await Future.delayed(const Duration(milliseconds: 2500));
    } catch (e) {
      debugPrint('scan err: $e');
    }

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

    final isStale = _lastSignature != null && signature == _lastSignature;
    _lastSignature = signature;

    final record = _ScanRecord(
      index: _scanIndex,
      time: DateTime.now(),
      bssidCount: map.length,
      rssiSum: rssiSum,
      signature: signature,
      isStale: isStale,
      canStartScanWasYes: canScanWasYes,
      top5Bssids: top5,
    );

    setState(() {
      _records.insert(0, record);
      if (_records.length > 30) _records.removeLast();
      _status = isStale
          ? '⚠️ Scan #$_scanIndex STALE (cached)'
          : '✓ Scan #$_scanIndex fresh (${map.length} BSSIDs)';
    });
  }

  @override
  Widget build(BuildContext context) {
    final totalStale = _records.where((r) => r.isStale).length;
    final totalFresh = _records.length - totalStale;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Test 3: WiFi Scan'),
        backgroundColor: Colors.purple,
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            color: Colors.purple.withValues(alpha: 0.1),
            child: Column(
              children: [
                Text(_status,
                    style: const TextStyle(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _statBox(
                        'Total', '${_records.length}', Colors.blue),
                    _statBox('Fresh', '$totalFresh', Colors.green),
                    _statBox('Stale', '$totalStale', Colors.red),
                  ],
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
                    onChanged: _scanning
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
                  child: ElevatedButton.icon(
                    onPressed: _scanning ? null : _start,
                    icon: const Icon(Icons.wifi_find),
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
                    onPressed: _scanning ? _stop : null,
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
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(8),
              itemCount: _records.length,
              itemBuilder: (_, i) {
                final r = _records[i];
                final timeStr =
                    '${r.time.minute.toString().padLeft(2, '0')}:${r.time.second.toString().padLeft(2, '0')}';
                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: r.isStale
                        ? Colors.red.withValues(alpha: 0.1)
                        : Colors.green.withValues(alpha: 0.05),
                    border: Border(
                      left: BorderSide(
                        color: r.isStale ? Colors.red : Colors.green,
                        width: 4,
                      ),
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text('#${r.index} @ $timeStr',
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold)),
                          const SizedBox(width: 12),
                          Text(r.isStale ? '⚠️ STALE' : '✓ FRESH',
                              style: TextStyle(
                                  color: r.isStale ? Colors.red : Colors.green,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12)),
                          const Spacer(),
                          Icon(
                              r.canStartScanWasYes
                                  ? Icons.check_circle
                                  : Icons.warning,
                              color: r.canStartScanWasYes
                                  ? Colors.green
                                  : Colors.orange,
                              size: 16),
                          const SizedBox(width: 4),
                          Text(
                              r.canStartScanWasYes
                                  ? 'startScan ok'
                                  : 'throttled',
                              style: const TextStyle(fontSize: 10)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${r.bssidCount} BSSIDs, RSSI sum: ${r.rssiSum}',
                        style: const TextStyle(fontSize: 12),
                      ),
                      Text(
                        'Sig: ${r.signature.length > 50 ? "${r.signature.substring(0, 50)}..." : r.signature}',
                        style: const TextStyle(
                            fontSize: 10,
                            fontFamily: 'monospace',
                            color: Colors.grey),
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
                  fontSize: 22, color: color, fontWeight: FontWeight.bold)),
        ],
      );
}
