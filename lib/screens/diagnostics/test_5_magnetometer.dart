// screens/diagnostics/test_5_magnetometer.dart
//
// Ø§Ø®ØªØ¨Ø§Ø± #5: ØªØ´Ø®ÙŠØµ Ø¹Ù…ÙŠÙ‚ Ù„Ù„Ù€ Magnetometer
//
// Ø§Ù„Ù‡Ø¯Ù:
//   - Ù†ØªØ£ÙƒØ¯ Ø¥Ø°Ø§ ÙƒØ§Ù† Ø§Ù„Ù€ magnetometer Ù…ÙˆØ¬ÙˆØ¯ ÙÙŠ Ø§Ù„Ø¬Ù‡Ø§Ø²
//   - Ù†Ø´Ø®Ù‘Øµ Ù„Ù…Ø§Ø°Ø§ ÙŠØ±Ø¬Ø¹ 0,0,0
//   - Ù†Ø­Ø§ÙˆÙ„ ØªÙØ¹ÙŠÙ„Ù‡ Ø¨Ø§Ù„Ù€ calibration
//
// Ø§Ù„Ø§Ø­ØªÙ…Ø§Ù„Ø§Øª:
//   (Ø£) Ù„Ø§ ÙŠÙˆØ¬Ø¯ hardware magnetometer ÙÙŠ Ø§Ù„Ø¬Ù‡Ø§Ø²
//   (Ø¨) Ø³Ø§Ù…Ø­ Ù…Ù† Ø§Ù„Ù†Ø¸Ø§Ù… Ø¨Ø³ Ù…Ø´ Ù…ÙØ¹Ù„
//   (Ø¬) ÙŠØ­ØªØ§Ø¬ calibration (Ø­Ø±ÙƒØ© Ø´ÙƒÙ„ 8)
//   (Ø¯) interference ÙƒÙ‡Ø±ÙˆÙ…ØºÙ†Ø§Ø·ÙŠØ³ÙŠ Ù…Ù† Ù…ØµØ¯Ø± Ù‚Ø±ÙŠØ¨
//
// ÙƒÙŠÙ ÙŠØ´ØªØºÙ„:
//   1. Ù†Ø³Ø£Ù„ Ø§Ù„Ù†Ø¸Ø§Ù… Ø¹Ù† Ù‚Ø§Ø¦Ù…Ø© Ø§Ù„Ø­Ø³Ø§Ø³Ø§Øª
//   2. Ù†Ø´ØªØ±Ùƒ ÙÙŠ magnetometer stream ÙˆÙ†Ø¹Ø¯ Ø§Ù„Ø¹ÙŠÙ†Ø§Øª
//   3. Ù†Ø´ØºÙ‘Ù„ Ø¹Ø¯Ø§Ø¯: ÙƒÙ… Ø¹ÙŠÙ†Ø© ÙˆØµÙ„ØªØŸ ÙƒÙ… Ù…Ù†Ù‡Ø§ != 0?
//   4. Ù†Ø¹Ø±Ø¶ Ø§Ù„Ù‚ÙŠÙ… Ø§Ù„Ø®Ø§Ù… Ù…Ø¹ Ø§Ù„ÙˆÙ‚Øª

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';
import '../../widgets/common/app_header.dart';

class _MagSample {
  final DateTime time;
  final double x, y, z, magnitude;
  _MagSample(this.time, this.x, this.y, this.z)
      : magnitude = sqrt(x * x + y * y + z * z);
}

class Test5MagnetometerScreen extends StatefulWidget {
  const Test5MagnetometerScreen({super.key});

  @override
  State<Test5MagnetometerScreen> createState() =>
      _Test5MagnetometerScreenState();
}

class _Test5MagnetometerScreenState extends State<Test5MagnetometerScreen> {
  StreamSubscription<MagnetometerEvent>? _magSub;

  // Counters
  int _samplesReceived = 0;
  int _samplesWithValue = 0; // magnitude > 0.5 Î¼T
  int _samplesZero = 0;
  DateTime? _firstSample;
  DateTime? _lastSample;

  // Current values
  double _x = 0, _y = 0, _z = 0;
  double _minMag = double.infinity;
  double _maxMag = 0;
  double _avgMag = 0;

  // Recent samples for variance check
  final List<_MagSample> _recent = [];
  static const int _recentSize = 50;

  // Diagnostic state
  String? _platformError;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _magSub?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _samplesReceived = 0;
      _samplesWithValue = 0;
      _samplesZero = 0;
      _firstSample = null;
      _lastSample = null;
      _minMag = double.infinity;
      _maxMag = 0;
      _platformError = null;
      _recent.clear();
    });

    try {
      _magSub = magnetometerEventStream(
        samplingPeriod: const Duration(milliseconds: 50),
      ).listen(
        _onMag,
        onError: (e) {
          setState(() => _platformError = e.toString());
        },
      );
    } on PlatformException catch (e) {
      setState(() =>
          _platformError = 'PlatformException: ${e.code} â€” ${e.message}');
    } catch (e) {
      setState(() => _platformError = 'Error: $e');
    }
  }

  void _onMag(MagnetometerEvent e) {
    _samplesReceived++;
    final mag = sqrt(e.x * e.x + e.y * e.y + e.z * e.z);
    _firstSample ??= DateTime.now();
    _lastSample = DateTime.now();

    if (mag < 0.1) {
      _samplesZero++;
    } else {
      _samplesWithValue++;
      if (mag < _minMag) _minMag = mag;
      if (mag > _maxMag) _maxMag = mag;
    }

    _x = e.x;
    _y = e.y;
    _z = e.z;

    _recent.add(_MagSample(DateTime.now(), e.x, e.y, e.z));
    if (_recent.length > _recentSize) _recent.removeAt(0);

    // Avg of last 50 (excluding zeros)
    final nonZero = _recent.where((s) => s.magnitude > 0.1).toList();
    if (nonZero.isNotEmpty) {
      _avgMag = nonZero.map((s) => s.magnitude).reduce((a, b) => a + b) /
          nonZero.length;
    }

    if (mounted) setState(() {});
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // Diagnostic verdict
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  ({String verdict, Color color, String details, List<String> tips})
      _diagnose() {
    if (_platformError != null) {
      return (
        verdict: 'ðŸ”´ SENSOR ERROR',
        color: Colors.red,
        details:
            'Ø§Ù„Ù†Ø¸Ø§Ù… Ø±ÙØ¶ Ø§Ù„ÙˆØµÙˆÙ„ Ù„Ù„Ù€ magnetometer:\n$_platformError',
        tips: [
          'Ø§Ù„Ø¬Ù‡Ø§Ø² Ù‚Ø¯ Ù„Ø§ ÙŠØ¯Ø¹Ù… magnetometer',
          'Ø¬Ø±Ø¨ Ø¥Ø¹Ø§Ø¯Ø© ØªØ´ØºÙŠÙ„ Ø§Ù„Ø¬Ù‡Ø§Ø²',
        ]
      );
    }

    if (_samplesReceived == 0) {
      return (
        verdict: 'â³ NO DATA YET',
        color: Colors.grey,
        details:
            'Ù„Ù… ØªØµÙ„ Ø£ÙŠ Ø¹ÙŠÙ†Ø§Øª Ø¨Ø¹Ø¯. Ø§Ù†ØªØ¸Ø± 2-3 Ø«ÙˆØ§Ù†...',
        tips: []
      );
    }

    final pctZero = (_samplesZero / _samplesReceived * 100).round();

    if (pctZero > 95) {
      return (
        verdict: 'ðŸ”´ MAGNETOMETER DEAD',
        color: Colors.red,
        details:
            '$_samplesReceived Ø¹ÙŠÙ†Ø§Øª ÙˆØµÙ„ØªØŒ Ù„ÙƒÙ† $pctZero% Ù…Ù†Ù‡Ø§ = ØµÙØ± ØªÙ…Ø§Ù…Ø§Ù‹.\n'
            'Ø§Ù„Ù€ stream ÙŠØ¹Ù…Ù„ Ù„ÙƒÙ† Ø§Ù„Ù€ sensor Ù„Ø§ ÙŠØ±Ø¬Ø¹ Ø¨ÙŠØ§Ù†Ø§Øª Ø­Ù‚ÙŠÙ‚ÙŠØ©.',
        tips: [
          '1. ØªØ­Ù‚Ù‚ Ù…Ù† Settings â†’ Apps â†’ Smart Campus â†’ Permissions',
          '2. Ø¬Ø±Ù‘Ø¨ ØªØ·Ø¨ÙŠÙ‚ "Sensors Toolbox" Ø£Ùˆ "Phyphox" Ù…Ù† Play Store '
              'â€” Ø¥Ø°Ø§ Ø§Ø´ØªØºÙ„ Ù‡Ù†Ø§Ùƒ = Ù…Ø´ÙƒÙ„Ø© ÙÙŠ ØªØ·Ø¨ÙŠÙ‚Ù†Ø§. Ø¥Ø°Ø§ Ù…Ø§ Ø§Ø´ØªØºÙ„ Ù‡Ù†Ø§Ùƒ = Ø§Ù„Ø¬Ù‡Ø§Ø² Ù…Ø§ Ø¹Ù†Ø¯Ù‡.',
          '3. Ø§Ù„Ø¬Ù‡Ø§Ø² Tecno/Infinix/Itel/Ø¨Ø¹Ø¶ Ø§Ù„Ø£Ø¬Ù‡Ø²Ø© Ø§Ù„Ø±Ø®ÙŠØµØ© Ù‚Ø¯ Ù„Ø§ ÙŠÙƒÙˆÙ† ÙÙŠÙ‡Ø§ magnetometer Ø£ØµÙ„Ø§Ù‹',
          '4. Ø­Ø§ÙˆÙ„ calibration: Ù„Ù Ø§Ù„Ù‡Ø§ØªÙ Ø¨Ø´ÙƒÙ„ Ø±Ù‚Ù… 8 Ù„Ù…Ø¯Ø© 10 Ø«ÙˆØ§Ù†',
        ]
      );
    }

    if (_avgMag < 10) {
      return (
        verdict: 'ðŸŸ  WEAK SIGNAL',
        color: Colors.orange,
        details:
            'Ù…ØªÙˆØ³Ø· Ø§Ù„Ù‚ÙŠÙ… = ${_avgMag.toStringAsFixed(1)} Î¼T (Ø§Ù„Ù…ØªÙˆÙ‚Ø¹ 25-65 Î¼T).\n'
            'Ø§Ù„Ù€ sensor Ø´ØºÙ‘Ø§Ù„ Ù„ÙƒÙ† Ø¥Ø´Ø§Ø±ØªÙ‡ Ø¶Ø¹ÙŠÙØ©.',
        tips: [
          'Ø§Ø¨ØªØ¹Ø¯ Ø¹Ù† Ø§Ù„Ø£Ø¬Ù‡Ø²Ø© Ø§Ù„Ø¥Ù„ÙƒØªØ±ÙˆÙ†ÙŠØ© (laptop, monitor)',
          'Ø§Ø¨ØªØ¹Ø¯ Ø¹Ù† Ø§Ù„Ø£Ø¨ÙˆØ§Ø¨ Ø§Ù„Ù…Ø¹Ø¯Ù†ÙŠØ© ÙˆØ§Ù„Ù€ AC',
          'Ø¬Ø±Ù‘Ø¨ calibration: Ø­Ø±Ù‘Ùƒ Ø§Ù„Ù‡Ø§ØªÙ Ø¨Ø´ÙƒÙ„ Ø±Ù‚Ù… 8',
        ]
      );
    }

    if (_avgMag > 80) {
      return (
        verdict: 'ðŸŸ  MAGNETIC INTERFERENCE',
        color: Colors.orange,
        details:
            'Ù…ØªÙˆØ³Ø· ${_avgMag.toStringAsFixed(1)} Î¼T â€” Ø£Ø¹Ù„Ù‰ Ù…Ù† Ø§Ù„Ù…ØªÙˆÙ‚Ø¹.\n'
            'ÙÙŠÙ‡ interference Ù…ØºÙ†Ø§Ø·ÙŠØ³ÙŠ Ù‚ÙˆÙŠ.',
        tips: [
          'Ø§Ø¨ØªØ¹Ø¯ Ø¹Ù† Ø§Ù„Ù…Ø¹Ø¯Ù† ÙˆØ§Ù„Ù€ speakers ÙˆØ§Ù„Ù€ DC motors',
        ]
      );
    }

    return (
      verdict: 'ðŸŸ¢ MAGNETOMETER OK',
      color: Colors.green,
      details:
          'Ù…ØªÙˆØ³Ø· ${_avgMag.toStringAsFixed(1)} Î¼T â€” Ø¶Ù…Ù† Ø§Ù„Ù†Ø·Ø§Ù‚ Ø§Ù„Ø·Ø¨ÙŠØ¹ÙŠ.\n'
          'Ø§Ù„Ù€ sensor ÙŠØ¹Ù…Ù„ Ø¨Ø´ÙƒÙ„ ØµØ­ÙŠØ­.',
      tips: []
    );
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // UI
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  @override
  Widget build(BuildContext context) {
    final result = _diagnose();
    final mag = sqrt(_x * _x + _y * _y + _z * _z);
    final ratePerSec = _firstSample == null || _lastSample == null
        ? 0.0
        : _samplesReceived /
            (_lastSample!.difference(_firstSample!).inMilliseconds / 1000.0 +
                0.001);

    return Scaffold(
      appBar:
          const AppHeader(title: 'Test 5: Magnetometer', showBackButton: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Verdict
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: result.color.withValues(alpha: 0.15),
                border: Border.all(color: result.color, width: 2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Text(result.verdict,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: result.color,
                      )),
                  const SizedBox(height: 8),
                  Text(result.details,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Live values
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Live Magnetometer (Î¼T)',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    _valueRow('X', _x, 'Î¼T'),
                    _valueRow('Y', _y, 'Î¼T'),
                    _valueRow('Z', _z, 'Î¼T'),
                    const Divider(),
                    _valueRow('|magnitude|', mag, 'Î¼T', bold: true),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Stats
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Statistics',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    _statRow('Samples received', '$_samplesReceived'),
                    _statRow('With value (>0.1 Î¼T)', '$_samplesWithValue'),
                    _statRow('Zero / near-zero', '$_samplesZero'),
                    _statRow(
                        'Sampling rate', '${ratePerSec.toStringAsFixed(1)} Hz'),
                    if (_samplesWithValue > 0) ...[
                      _statRow(
                          'Min magnitude', '${_minMag.toStringAsFixed(2)} Î¼T'),
                      _statRow(
                          'Max magnitude', '${_maxMag.toStringAsFixed(2)} Î¼T'),
                      _statRow(
                          'Avg magnitude', '${_avgMag.toStringAsFixed(2)} Î¼T'),
                    ],
                  ],
                ),
              ),
            ),

            // Tips
            if (result.tips.isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                color: Colors.amber.withValues(alpha: 0.1),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('ðŸ”§ Ø®Ø·ÙˆØ§Øª Ù„Ù„Ø­Ù„:',
                          style: TextStyle(
                              fontSize: 14, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      ...result.tips.map((t) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Text('â€¢ $t',
                                style: const TextStyle(fontSize: 12)),
                          )),
                    ],
                  ),
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Calibration UI
            Card(
              color: Colors.blue.withValues(alpha: 0.05),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('ðŸ“ Ù…Ø­Ø§ÙˆÙ„Ø© Calibration',
                        style: TextStyle(
                            fontSize: 14, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    const Text(
                      'Ø­Ø±Ù‘ÙƒÙŠ Ø§Ù„Ù‡Ø§ØªÙ Ø¨Ø´ÙƒÙ„ Ø±Ù‚Ù… "8" Ø¨Ø¨Ø·Ø¡ Ù„Ù…Ø¯Ø© 10 Ø«ÙˆØ§Ù†.\n'
                      'Ù‡Ø§Ø¯ ÙŠØ¬Ø¨Ø± Ø§Ù„Ù†Ø¸Ø§Ù… ÙŠØ¹ÙŠØ¯ calibration Ù„Ù„Ù€ magnetometer.\n'
                      'Ø¨Ø¹Ø¯Ù‡Ø§ Ø´ÙˆÙÙŠ Ø¥Ø°Ø§ Ø§Ù„Ù‚ÙŠÙ… ØªØºÙŠØ±Øª.',
                      style: TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                    ElevatedButton.icon(
                      onPressed: _start,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Reset Counters'),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),
            Card(
              color: Colors.grey.withValues(alpha: 0.1),
              child: const Padding(
                padding: EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        'ðŸ” ÙƒÙŠÙ ØªØªØ£ÙƒØ¯ Ø¥Ø°Ø§ Ø§Ù„Ù€ Magnetometer Ù…ÙˆØ¬ÙˆØ¯ hardware:',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.bold)),
                    SizedBox(height: 6),
                    Text(
                      '1. Ù†Ø²Ù‘Ù„ ØªØ·Ø¨ÙŠÙ‚ "Sensor Box" Ù…Ù† Play Store\n'
                      '2. Ø´ÙˆÙ Ø¥Ø°Ø§ magnetometer ÙŠØ¸Ù‡Ø± ÙÙŠ Ø§Ù„Ù‚Ø§Ø¦Ù…Ø©\n'
                      '3. Ø¥Ø°Ø§ Ù…Ø§ Ø¸Ù‡Ø± = Ø§Ù„Ø¬Ù‡Ø§Ø² Ù…Ø§ Ø¹Ù†Ø¯Ù‡ hardware\n'
                      '4. Ø¥Ø°Ø§ Ø¸Ù‡Ø± ÙˆØ´ØºÙ‘Ø§Ù„ = Ø§Ù„Ù…Ø´ÙƒÙ„Ø© ÙÙŠ ØªØ·Ø¨ÙŠÙ‚Ù†Ø§',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _valueRow(String label, double value, String unit,
      {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 110,
            child: Text(label,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  fontWeight: bold ? FontWeight.bold : FontWeight.normal,
                )),
          ),
          Expanded(
            child: Text(
              value.toStringAsFixed(3),
              style: TextStyle(
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
                color: bold ? Colors.teal : null,
              ),
            ),
          ),
          Text(unit, style: const TextStyle(fontSize: 11, color: Colors.grey)),
        ],
      ),
    );
  }

  Widget _statRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Text(value,
              style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13,
                  fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
