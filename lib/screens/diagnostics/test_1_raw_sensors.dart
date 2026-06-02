// screens/diagnostics/test_1_raw_sensors.dart
//
// اختبار #1: عرض بيانات الحساسات الخام
//
// الهدف:
//   - نتأكد إن الحساسات تشتغل أصلاً
//   - نشوف القيم لما الهاتف ثابت vs لما تمشي vs لما تحركي يدك
//   - نقيس "noise floor" — الـ peaks لما واقفة
//
// المتوقع:
//   - واقفة: userAccel magnitude < 0.5 m/s² (noise فقط)
//   - تمشي: peaks 1.5-3.0 m/s² بإيقاع منتظم (كل ~0.5s)
//   - تحركي يد: peaks 4-8 m/s² لكن غير منتظمة

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:sensors_plus/sensors_plus.dart';

class Test1RawSensorsScreen extends StatefulWidget {
  const Test1RawSensorsScreen({super.key});

  @override
  State<Test1RawSensorsScreen> createState() => _Test1RawSensorsScreenState();
}

class _Test1RawSensorsScreenState extends State<Test1RawSensorsScreen> {
  StreamSubscription? _userAccelSub;
  StreamSubscription? _accelSub;
  StreamSubscription? _magSub;
  StreamSubscription? _gyroSub;

  // Latest readings
  double _uaX = 0, _uaY = 0, _uaZ = 0, _uaMag = 0;
  double _aX = 0, _aY = 0, _aZ = 9.81;
  double _mX = 0, _mY = 0, _mZ = 0;
  double _gX = 0, _gY = 0, _gZ = 0;

  // Statistics (sliding window, 100 samples)
  final List<double> _uaMagHistory = [];
  double _uaMagMin = double.infinity;
  double _uaMagMax = 0;
  double _uaMagAvg = 0;
  int _peakCount = 0; // peaks > 1.5 m/s²

  static const int _historySize = 250; // ~5 seconds at 20ms

  @override
  void initState() {
    super.initState();
    _startSensors();
  }

  @override
  void dispose() {
    _userAccelSub?.cancel();
    _accelSub?.cancel();
    _magSub?.cancel();
    _gyroSub?.cancel();
    super.dispose();
  }

  void _startSensors() {
    _userAccelSub = userAccelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 20),
    ).listen((e) {
      final mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
      _uaX = e.x;
      _uaY = e.y;
      _uaZ = e.z;
      _uaMag = mag;

      _uaMagHistory.add(mag);
      if (_uaMagHistory.length > _historySize) {
        _uaMagHistory.removeAt(0);
      }

      // Recompute stats
      _uaMagMin = _uaMagHistory.reduce(min);
      _uaMagMax = _uaMagHistory.reduce(max);
      _uaMagAvg =
          _uaMagHistory.reduce((a, b) => a + b) / _uaMagHistory.length;
      _peakCount = _uaMagHistory.where((v) => v > 1.5).length;

      if (mounted) setState(() {});
    });

    _accelSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      _aX = e.x;
      _aY = e.y;
      _aZ = e.z;
    });

    _magSub = magnetometerEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      _mX = e.x;
      _mY = e.y;
      _mZ = e.z;
    });

    _gyroSub = gyroscopeEventStream(
      samplingPeriod: const Duration(milliseconds: 50),
    ).listen((e) {
      _gX = e.x;
      _gY = e.y;
      _gZ = e.z;
    });
  }

  Color _judgmentColor() {
    if (_uaMagAvg < 0.3) return Colors.green; // stationary
    if (_uaMagAvg < 1.5) return Colors.orange; // mild movement
    return Colors.red; // active movement
  }

  String _judgment() {
    if (_uaMagAvg < 0.3 && _peakCount < 5) return 'STATIONARY 🛑';
    if (_uaMagAvg < 0.8 && _peakCount < 20) return 'MILD MOVEMENT 🤚';
    if (_peakCount > 30) return 'WALKING / SHAKING 🚶';
    return 'UNCERTAIN ❓';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Test 1: Raw Sensors'),
        backgroundColor: Colors.blue,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Verdict card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _judgmentColor().withValues(alpha: 0.15),
                border: Border.all(color: _judgmentColor(), width: 2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(
                    _judgment(),
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: _judgmentColor(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Last 5s window:\n'
                    'Avg magnitude: ${_uaMagAvg.toStringAsFixed(2)} m/s²\n'
                    'Max: ${_uaMagMax.toStringAsFixed(2)}, Min: ${_uaMagMin.toStringAsFixed(2)}\n'
                    'Peaks > 1.5: $_peakCount / ${_uaMagHistory.length}',
                    style: const TextStyle(fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            _sensorCard(
              'User Accelerometer (gravity removed)',
              'هذا اللي PDR يستخدمه لاكتشاف الخطوات',
              {
                'X': _uaX,
                'Y': _uaY,
                'Z': _uaZ,
                '|magnitude|': _uaMag,
              },
              unit: 'm/s²',
              highlight: _uaMag > 1.5,
            ),
            _sensorCard(
              'Raw Accelerometer (with gravity)',
              'gravity vector ~9.81 لما الهاتف ثابت',
              {'X': _aX, 'Y': _aY, 'Z': _aZ},
              unit: 'm/s²',
            ),
            _sensorCard(
              'Magnetometer',
              'للـ compass heading. لازم تكون قيم متغيرة وغير صفرية',
              {'X': _mX, 'Y': _mY, 'Z': _mZ},
              unit: 'μT',
              warning: (_mX.abs() + _mY.abs() + _mZ.abs()) < 5
                  ? 'القيم صغيرة جداً - magnetometer قد لا يعمل'
                  : null,
            ),
            _sensorCard(
              'Gyroscope',
              'rotation rate. صفر لما ثابت',
              {'X': _gX, 'Y': _gY, 'Z': _gZ},
              unit: 'rad/s',
            ),

            const SizedBox(height: 16),
            const Card(
              child: Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  'كيف تختبري:\n\n'
                  '1. ضعي الهاتف على الطاولة 5 ثوان\n'
                  '   → المتوقع: STATIONARY 🛑\n\n'
                  '2. حركي يدك بالهاتف مرة وحدة\n'
                  '   → المتوقع: MILD MOVEMENT 🤚\n\n'
                  '3. امشي 5 خطوات\n'
                  '   → المتوقع: WALKING 🚶\n'
                  '   → Peaks لازم تكون 15-25\n\n'
                  'لو "MILD MOVEMENT" تظهر بدون مشي = الـ thresholds عالية جداً',
                  style: TextStyle(fontSize: 13),
                ),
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
    bool highlight = false,
    String? warning,
  }) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: highlight ? Colors.red.withValues(alpha: 0.05) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.bold)),
            Text(subtitle,
                style: const TextStyle(fontSize: 11, color: Colors.grey)),
            if (warning != null)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(warning,
                    style: const TextStyle(
                        color: Colors.red, fontSize: 11)),
              ),
            const SizedBox(height: 8),
            ...values.entries.map((e) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      SizedBox(
                          width: 100,
                          child: Text(e.key,
                              style: const TextStyle(
                                  fontFamily: 'monospace', fontSize: 13))),
                      Text(
                        e.value.toStringAsFixed(3),
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(unit,
                          style:
                              const TextStyle(fontSize: 11, color: Colors.grey)),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }
}
