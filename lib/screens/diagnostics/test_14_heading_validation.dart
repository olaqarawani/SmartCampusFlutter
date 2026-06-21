// screens/diagnostics/test_14_heading_validation.dart
//
// Test 14: Heading Validation (read-only diagnosis).
//
// After calibrating in Test 13 (Save & Apply), this checks whether the CORRECTED
// heading (CompassService.mapHeadingDeg — the SAME value the live arrow and PDR
// use) is actually accurate for each map direction. For each direction it
// collects ~2 s of samples, circular-averages the raw magnetic AND the
// calibrated heading, computes the error vs the expected map angle, and grades
// it PASS (≤10°) / WARNING (≤20°) / FAIL (>20°). A summary then diagnoses whether
// the whole map needs a single global offset, or the 8-direction table should be
// recaptured. It changes NOTHING about navigation — validation only.

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../config/heading_calibration_store.dart';
import '../../services/compass_service.dart';
import '../../widgets/common/app_header.dart';

class Test14HeadingValidationScreen extends StatefulWidget {
  const Test14HeadingValidationScreen({super.key});

  @override
  State<Test14HeadingValidationScreen> createState() =>
      _Test14HeadingValidationScreenState();
}

class _DirResult {
  final double target;
  final String name;
  final double rawAvg;
  final double calAvg;
  final double error; // absolute circular error vs target (deg)
  final double signed; // signed circular error (calAvg − target)
  const _DirResult(this.target, this.name, this.rawAvg, this.calAvg, this.error,
      this.signed);
}

class _Test14HeadingValidationScreenState
    extends State<Test14HeadingValidationScreen> {
  static const List<(String, double)> _dirs = [
    ('▲ UP / N', 0),
    ('◥ NE', 45),
    ('► RIGHT / E', 90),
    ('◢ SE', 135),
    ('▼ DOWN / S', 180),
    ('◣ SW', 225),
    ('◄ LEFT / W', 270),
    ('◤ NW', 315),
  ];

  final CompassService _compass = CompassService();
  Timer? _ui;

  final Map<double, _DirResult> _results = {};
  // Test-13 calibration table, loaded for the combined export.
  List<({double target, double measured})>? _table;

  Timer? _capture;
  double? _capturingTarget;
  String _capturingName = '';
  int _captureMs = 0;
  final List<double> _rawSamples = [];
  final List<double> _calSamples = [];

  @override
  void initState() {
    super.initState();
    _compass.loadPersistedOffset(); // load the Test-13 table from storage
    _compass.start();
    _loadSaved();
    _ui = Timer.periodic(const Duration(milliseconds: 100),
        (_) => mounted ? setState(() {}) : null);
  }

  // Load previously saved Test-13 table + Test-14 results so they persist
  // across app restarts and can be re-exported.
  Future<void> _loadSaved() async {
    final table = await HeadingCalibrationStore.loadTable();
    final saved = await HeadingCalibrationStore.loadValidation();
    if (!mounted) return;
    setState(() {
      _table = table;
      if (saved != null) {
        for (final m in saved) {
          final t = (m['t'] as num).toDouble();
          _results[t] = _DirResult(
            t,
            (m['name'] ?? '').toString(),
            (m['raw'] as num).toDouble(),
            (m['cal'] as num).toDouble(),
            (m['err'] as num).toDouble(),
            (m['signed'] as num).toDouble(),
          );
        }
      }
    });
  }

  // Persist the current Test-14 results.
  void _persist() {
    final rows = _results.values
        .map((r) => {
              't': r.target,
              'name': r.name,
              'raw': r.rawAvg,
              'cal': r.calAvg,
              'err': r.error,
              'signed': r.signed,
              'verdict': _verdict(r.error),
            })
        .toList();
    HeadingCalibrationStore.saveValidation(rows);
  }

  @override
  void dispose() {
    _ui?.cancel();
    _capture?.cancel();
    _compass.stop();
    super.dispose();
  }

  void _startCapture(double target, String name) {
    if (_capturingTarget != null) return;
    if (!_compass.hasFix) {
      _toast('No compass fix yet — move away from metal/interference');
      return;
    }
    _rawSamples.clear();
    _calSamples.clear();
    setState(() {
      _capturingTarget = target;
      _capturingName = name;
      _captureMs = 2000;
    });
    _capture = Timer.periodic(const Duration(milliseconds: 80), (t) {
      _rawSamples.add(_compass.headingDeg); // raw magnetic
      _calSamples
          .add(_compass.mapHeadingDeg); // CALIBRATED (table) — same as live
      _captureMs -= 80;
      if (_captureMs <= 0) {
        t.cancel();
        final rawAvg = _circMean(_rawSamples);
        final calAvg = _circMean(_calSamples);
        final signed = _circSigned(calAvg, target);
        setState(() {
          _results[target] =
              _DirResult(target, name, rawAvg, calAvg, signed.abs(), signed);
          _capturingTarget = null;
        });
        _persist(); // save Test-14 results
      } else {
        setState(() {});
      }
    });
  }

  double _circMean(List<double> degs) {
    if (degs.isEmpty) return 0;
    double s = 0, c = 0;
    for (final d in degs) {
      final r = d * pi / 180.0;
      s += sin(r);
      c += cos(r);
    }
    return (atan2(s, c) * 180.0 / pi + 360) % 360;
  }

  // signed shortest difference a−b in (−180, 180]
  double _circSigned(double a, double b) {
    var x = (a - b) % 360;
    if (x > 180) x -= 360;
    if (x < -180) x += 360;
    return x;
  }

  String _verdict(double err) =>
      err <= 10 ? 'PASS' : (err <= 20 ? 'WARN' : 'FAIL');
  Color _verdictColor(double err) =>
      err <= 10 ? Colors.green : (err <= 20 ? Colors.orange : Colors.red);

  String _facing(double mapHeading) {
    final h = (mapHeading % 360 + 360) % 360;
    const names = ['UP', 'NE', 'RIGHT', 'SE', 'DOWN', 'SW', 'LEFT', 'NW'];
    return names[(((h + 22.5) % 360) / 45).floor() % 8];
  }

  void _toast(String m) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), duration: const Duration(seconds: 2)));

  String _buildReport() {
    final b = StringBuffer();
    b.writeln('=== Smart Campus — Heading Calibration Export ===');
    b.writeln('table applied: ${_compass.usingTable}');
    b.writeln('calibration: ${_compass.calibrationSummary}');
    b.writeln('');
    b.writeln(
        '[Test 13 — calibration table]  target(map) -> measured(magnetic)');
    if (_table == null || _table!.isEmpty) {
      b.writeln('(no Test-13 table saved)');
    } else {
      final t = [..._table!]..sort((a, c) => a.target.compareTo(c.target));
      for (final p in t) {
        b.writeln('${p.target.toStringAsFixed(0).padLeft(3)} -> '
            '${p.measured.toStringAsFixed(1)}');
      }
    }
    b.writeln('');
    b.writeln('[Test 14 — validation]');
    b.writeln('dir | expected | rawAvg | calAvg | error(signed) | verdict');
    for (final d in _dirs) {
      final r = _results[d.$2];
      if (r == null) continue;
      b.writeln('${r.name} | ${r.target.toStringAsFixed(0)} | '
          '${r.rawAvg.toStringAsFixed(1)} | ${r.calAvg.toStringAsFixed(1)} | '
          '${r.signed >= 0 ? '+' : ''}${r.signed.toStringAsFixed(1)} | ${_verdict(r.error)}');
    }
    final s = _summary();
    if (s != null) {
      b.writeln('avg error: ${s.avgAbs.toStringAsFixed(1)}°  '
          'max error: ${s.maxAbs.toStringAsFixed(1)}°  '
          'mean signed: ${s.meanSigned.toStringAsFixed(1)}°  '
          'spread: ${s.spread.toStringAsFixed(1)}°');
      b.writeln('diagnosis: ${s.diagnosis}');
    }
    return b.toString();
  }

  ({
    double avgAbs,
    double maxAbs,
    double meanSigned,
    double spread,
    String diagnosis
  })? _summary() {
    if (_results.isEmpty) return null;
    final signed = _results.values.map((r) => r.signed).toList();
    final abs = signed.map((e) => e.abs()).toList();
    final avgAbs = abs.reduce((a, b) => a + b) / abs.length;
    final maxAbs = abs.reduce((a, b) => max(a, b));
    final meanSigned = signed.reduce((a, b) => a + b) / signed.length;
    final spread =
        signed.reduce((a, b) => max(a, b)) - signed.reduce((a, b) => min(a, b));

    String diagnosis;
    if (avgAbs <= 10 && maxAbs <= 10) {
      diagnosis = '✓ Calibration is accurate (all directions ≤10°).';
    } else if (spread <= 12) {
      diagnosis =
          '↻ All directions are off by a SIMILAR amount (~${meanSigned.toStringAsFixed(0)}°). '
          'A single GLOBAL map offset of ${(-meanSigned).toStringAsFixed(0)}° would fix it '
          '(or redo Test 13 facing rotated by that amount).';
    } else {
      diagnosis =
          '⚠ Errors VARY by direction (spread ${spread.toStringAsFixed(0)}°). '
          'The compass is non-uniformly distorted — RECAPTURE Test 13, holding the '
          'phone flat & steady, away from metal/electronics.';
    }
    return (
      avgAbs: avgAbs,
      maxAbs: maxAbs,
      meanSigned: meanSigned,
      spread: spread,
      diagnosis: diagnosis
    );
  }

  @override
  Widget build(BuildContext context) {
    final mag = _compass.headingDeg;
    final cal = _compass.mapHeadingDeg;
    final s = _summary();

    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 14: Heading Validation', showBackButton: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: (_compass.usingTable ? Colors.green : Colors.orange)
                    .withValues(alpha: 0.10),
                border: Border.all(
                    color: _compass.usingTable
                        ? Colors.green.shade300
                        : Colors.orange.shade300),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _compass.usingTable
                    ? '✓ Test-13 calibration table is ACTIVE (used by the live arrow + PDR).\n'
                        'Face each direction below and hold ~2 s to validate it.'
                    : '⚠ No Test-13 table applied. Do Test 13 → Save & Apply first, '
                        'otherwise this validates the raw/uncalibrated heading.',
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
            const SizedBox(height: 10),

            // Live readout
            _row('Raw magnetic', '${mag.toStringAsFixed(1)}°'),
            _row('Calibrated (cal/arrow)', '${cal.toStringAsFixed(1)}°'),
            _row('Facing (calibrated)', _facing(cal)),
            _row('Field / Tilt',
                '${_compass.fieldUt.toStringAsFixed(0)} µT / ${_compass.tiltDeg.toStringAsFixed(0)}°'),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('Calibration: ${_compass.calibrationSummary}',
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _compass.usingLinearFit
                          ? Colors.green.shade700
                          : Colors.orange.shade800)),
            ),
            const SizedBox(height: 10),

            if (_capturingTarget != null)
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '⏳ Hold steady facing $_capturingName … '
                  '${(_captureMs / 1000).toStringAsFixed(1)}s',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, color: Colors.deepOrange),
                ),
              ),

            // Direction buttons
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 2.6,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              children: _dirs.map((d) {
                final r = _results[d.$2];
                final busy = _capturingTarget != null;
                final color = r == null ? Colors.teal : _verdictColor(r.error);
                return ElevatedButton(
                  onPressed: busy ? null : () => _startCapture(d.$2, d.$1),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: color, foregroundColor: Colors.white),
                  child: Text(
                    r == null
                        ? '${d.$1}\n(${d.$2.toStringAsFixed(0)}°)'
                        : '${d.$1}\nerr ${r.signed >= 0 ? '+' : ''}${r.signed.toStringAsFixed(0)}°  ${_verdict(r.error)}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 11),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),

            // Summary table
            if (_results.isNotEmpty) ...[
              const Text('Summary',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              const SizedBox(height: 4),
              Container(
                color: Colors.grey.shade200,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: const Row(children: [
                  _Cell('dir', 64, bold: true),
                  _Cell('exp', 36, bold: true),
                  _Cell('raw', 44, bold: true),
                  _Cell('cal', 44, bold: true),
                  _Cell('err', 44, bold: true),
                  _Cell('', 44, bold: true),
                ]),
              ),
              ..._dirs.where((d) => _results.containsKey(d.$2)).map((d) {
                final r = _results[d.$2]!;
                return Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                      border: Border(
                          bottom: BorderSide(color: Colors.grey.shade200))),
                  child: Row(children: [
                    _Cell(r.name.replaceAll(RegExp(r'[▲◥►◢▼◣◄◤ ]'), ''), 64),
                    _Cell(r.target.toStringAsFixed(0), 36),
                    _Cell(r.rawAvg.toStringAsFixed(0), 44),
                    _Cell(r.calAvg.toStringAsFixed(0), 44),
                    _Cell(
                        '${r.signed >= 0 ? '+' : ''}${r.signed.toStringAsFixed(0)}',
                        44),
                    SizedBox(
                      width: 44,
                      child: Text(_verdict(r.error),
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _verdictColor(r.error))),
                    ),
                  ]),
                );
              }),
              const SizedBox(height: 8),
              if (s != null)
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.teal.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'avg error ${s.avgAbs.toStringAsFixed(1)}°   ·   '
                        'max error ${s.maxAbs.toStringAsFixed(1)}°   ·   '
                        'spread ${s.spread.toStringAsFixed(1)}°',
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 6),
                      Text(s.diagnosis,
                          style: const TextStyle(fontSize: 12, height: 1.4)),
                    ],
                  ),
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _buildReport()));
                        _toast('Results copied to clipboard');
                      },
                      icon: const Icon(Icons.copy, size: 16),
                      label: const Text('Copy T13+T14'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () {
                        HeadingCalibrationStore.clearValidation();
                        setState(() => _results.clear());
                      },
                      style:
                          OutlinedButton.styleFrom(foregroundColor: Colors.red),
                      child: const Text('Clear'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // Raw report (selectable for manual copy/paste)
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                child: SelectableText(_buildReport(),
                    style:
                        const TextStyle(fontFamily: 'monospace', fontSize: 11)),
              ),
            ],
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
                width: 170,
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

class _Cell extends StatelessWidget {
  final String text;
  final double width;
  final bool bold;
  const _Cell(this.text, this.width, {this.bold = false});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Text(text,
          style: TextStyle(
              fontFamily: 'monospace',
              fontSize: 11,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
    );
  }
}
