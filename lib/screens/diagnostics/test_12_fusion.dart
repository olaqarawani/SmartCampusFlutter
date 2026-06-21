// screens/diagnostics/test_12_fusion.dart
//
// Test 12: PDR ⊕ Wi-Fi/GNN fusion + candidate reranking + freshness.
//
// Shows the whole decision in one place (the user's diagnostics #3, #4, #5):
//   • initial Wi-Fi position (the anchor),
//   • live PDR position + PDR distance walked since the last fix,
//   • the GNN top-5 candidates with probability,
//   • the distance from the PDR position to EACH candidate's door,
//   • the final fused room and WHY it won (per-candidate score breakdown),
//   • whether the scan was FRESH or CACHED, and whether the marker last moved
//     because of PDR or a Wi-Fi correction.
//
// Walk from room 304 toward 306 and tap "Scan & Correct": even if the GNN's
// top-1 is 304, the fused result should flip to 306 because PDR puts you at its
// door — visible in the score table.

import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../../config/map_calibration.dart';
import '../../services/wifi_localization_service.dart';
import '../../services/pdr_service.dart';
import '../../services/compass_service.dart';
import '../../services/fusion_engine.dart';
import '../../widgets/common/app_header.dart';

class Test12FusionScreen extends StatefulWidget {
  const Test12FusionScreen({super.key});

  @override
  State<Test12FusionScreen> createState() => _Test12FusionScreenState();
}

class _Test12FusionScreenState extends State<Test12FusionScreen> {
  final WifiLocalizationService _wifi = WifiLocalizationService();
  final PdrService _pdr = PdrService();
  final CompassService _compass = CompassService();
  final FusionEngine _fusion = FusionEngine();

  bool _started = false;
  bool _busy = false;
  Timer? _ui;

  String? _initialZone;
  double? _initialPx, _initialPy;

  bool? _lastFresh;
  String _lastGnnTop = '';
  FusionResult? _lastFused;
  List<CandidateScore> _scores = const [];
  String _curSig = '';
  String _prevSig = '';
  int _appliedSteps = 0;
  DateTime? _lastStepAt;
  DateTime? _lastCorrAt;
  String _banner = 'Tap Start to localize, then walk and Scan & Correct.';

  @override
  void dispose() {
    _ui?.cancel();
    _pdr.stop();
    _compass.stop();
    super.dispose();
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _banner = 'Requesting permissions + first scan…';
    });
    final ok = await _wifi.requestPermissions();
    if (!ok) {
      setState(() {
        _busy = false;
        _banner = '❌ Location permission denied.';
      });
      return;
    }
    await _compass.loadPersistedOffset();
    await _wifi.newSession();
    _wifi.resetFreshnessGate();
    try {
      final readings = await _wifi.scan();
      _wifi.checkAndUpdateFreshness(readings);
      if (readings.isEmpty) throw Exception('No Wi-Fi found');
      final r = await _wifi.localizeBssid(readings, useSmoothing: false);

      final anchor = RoomAnchors.resolve(r.location, r.floor) ??
          (r.sourcePx != null && r.sourcePy != null
              ? (r.sourcePx!, r.sourcePy!)
              : null);
      final s = MapCalibration.pxPerMeter(r.floor);
      _fusion.pixelsPerMeterX = s.$1;
      _fusion.pixelsPerMeterY = s.$2;
      _fusion.reset(
        startPx: anchor?.$1 ?? 170,
        startPy: anchor?.$2 ?? 300,
        startFloor: r.floor,
      );
      _initialZone = r.location;
      _initialPx = _fusion.px;
      _initialPy = _fusion.py;
      _lastFresh = true;
      _lastGnnTop = r.location;
      _appliedSteps = 0;
      _lastStepAt = null;
      _lastCorrAt = DateTime.now();

      _compass.start();
      _pdr.start(_onStep);
      _ui = Timer.periodic(const Duration(milliseconds: 200),
          (_) => mounted ? setState(() {}) : null);
      setState(() {
        _started = true;
        _busy = false;
        _banner = '✓ Anchored at ${r.location}. Walk, then Scan & Correct.';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _banner = '❌ ${e.toString().split("\n").first}';
      });
    }
  }

  void _onStep(PdrStep step) {
    final heading = _compass.hasFix ? _compass.mapHeadingDeg : null;
    final preX = _fusion.px ?? 0, preY = _fusion.py ?? 0;
    _fusion.onStep(stepMeters: step.stepLengthMeters, mapHeadingDeg: heading);
    final moved = sqrt(
        pow((_fusion.px ?? 0) - preX, 2) + pow((_fusion.py ?? 0) - preY, 2));
    if (moved > 0.1) _appliedSteps++;
    _lastStepAt = DateTime.now();
    setState(() => _banner =
        '👟 PDR step ${step.totalSteps} → (${_fusion.px!.toStringAsFixed(0)}, ${_fusion.py!.toStringAsFixed(0)})  '
            '[${_fusion.distSinceAnchor.toStringAsFixed(0)} px since fix]');
  }

  String _ageOf(DateTime? t) =>
      t == null ? '—' : '${DateTime.now().difference(t).inSeconds}s ago';

  Future<void> _scanAndCorrect() async {
    if (_busy || !_started) return;
    setState(() {
      _busy = true;
      _banner = 'Scanning…';
    });
    try {
      final readings = await _wifi.scan();
      // Capture signatures BEFORE the freshness gate updates its stored value.
      _prevSig = _wifi.lastSignature ?? '';
      _curSig = _wifi.signatureOf(readings);
      final fresh = _wifi.checkAndUpdateFreshness(readings);
      _lastFresh = fresh;
      if (readings.isEmpty) {
        setState(() {
          _busy = false;
          _banner = 'No Wi-Fi found.';
        });
        return;
      }
      if (!fresh) {
        // Mirror production: a cached scan is ignored — PDR keeps the position.
        final noPdr = _fusion.distSinceAnchor < 1.0;
        setState(() {
          _busy = false;
          _banner = noPdr
              ? '⚠ CACHED Wi-Fi ignored — AND PDR has no movement (walk, or check Test 11).'
              : '⚠ CACHED Wi-Fi ignored — PDR kept moving you (${_fusion.distSinceAnchor.toStringAsFixed(0)} px).';
        });
        return;
      }
      final r = await _wifi.localizeBssid(readings, useSmoothing: true);
      _lastGnnTop = r.location;
      final cands = _candidates(r);
      final gnnPixel = MapCalibration.meterToPixel(r.x, r.y, r.floor);
      final fused = _fusion.onGnnFix(
        candidates: cands,
        gnnFloor: r.floor,
        confidence: r.confidence,
        gnnPx: gnnPixel.$1,
        gnnPy: gnnPixel.$2,
        use2d: _compass.headingCalibrated,
      );
      _lastCorrAt = DateTime.now();
      setState(() {
        _busy = false;
        _lastFused = fused;
        _scores = _fusion.lastScores;
        _banner = fused.overrodeGnn
            ? '✓ Wi-Fi FRESH — fused ${fused.zone} (PDR overrode GNN ${r.location})'
            : '✓ Wi-Fi FRESH — fused ${fused.zone}';
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _banner = '❌ ${e.toString().split("\n").first}';
      });
    }
  }

  String _freshAge() {
    final t = _wifi.lastFreshAt;
    if (t == null) return '—';
    return '${DateTime.now().difference(t).inSeconds}s ago';
  }

  List<AnchorCandidate> _candidates(LocalizationResult r) {
    final list = <AnchorCandidate>[];
    final seen = <String>{};
    void add(String zone, double prob) {
      if (zone.isEmpty || seen.contains(zone)) return;
      seen.add(zone);
      final a = RoomAnchors.resolve(zone, r.floor);
      list.add(AnchorCandidate(zone, prob, a?.$1, a?.$2));
    }

    if (r.top5.isNotEmpty) {
      for (final c in r.top5) {
        add(c.zone, c.prob);
      }
    } else {
      add(r.location, r.confidence);
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final heading = _compass.hasFix ? _compass.mapHeadingDeg : null;

    return Scaffold(
      appBar: const AppHeader(
          title: 'Test 12: PDR + Wi-Fi Fusion', showBackButton: true),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Banner
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.deepOrange.withValues(alpha: 0.08),
                border: Border.all(color: Colors.deepOrange.shade200),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(_banner,
                  style: const TextStyle(fontSize: 13, height: 1.3)),
            ),
            const SizedBox(height: 10),

            // Controls
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _busy || _started ? null : _start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: ElevatedButton.icon(
                    onPressed: _busy || !_started ? null : _scanAndCorrect,
                    icon: const Icon(Icons.wifi_find),
                    label: const Text('Scan & Correct'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.deepOrange,
                        foregroundColor: Colors.white),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Positions
            _section('Positions', [
              _kv('Initial Wi-Fi',
                  '${_initialZone ?? "—"}  (${_initialPx?.toStringAsFixed(0) ?? "—"}, ${_initialPy?.toStringAsFixed(0) ?? "—"})'),
              _kv(
                  'Live (PDR) position',
                  _fusion.px == null
                      ? '—'
                      : '(${_fusion.px!.toStringAsFixed(0)}, ${_fusion.py!.toStringAsFixed(0)})'),
              _kv('PDR running',
                  '${_pdr.running ? "yes" : "no"}  ·  ${_pdr.sampleCount} samples'),
              _kv('Steps det / applied', '${_pdr.stepCount} / $_appliedSteps'),
              _kv('PDR since last fix',
                  '${_fusion.distSinceAnchor.toStringAsFixed(0)} px'),
              _kv('Last step / corr',
                  '${_ageOf(_lastStepAt)} / ${_ageOf(_lastCorrAt)}'),
              _kv(
                  'Heading',
                  heading == null
                      ? '— (no fix)'
                      : '${heading.toStringAsFixed(0)}° ${_compass.headingCalibrated ? "(map)" : "(raw)"}'),
              _kv(
                  'Last scan',
                  _lastFresh == null
                      ? '—'
                      : (_lastFresh! ? 'FRESH' : 'CACHED (ignored)')),
              _kv('Fresh scan age', _freshAge()),
              _kv(
                  'Prev signature',
                  _prevSig.isEmpty
                      ? '—'
                      : _prevSig.substring(0, min(_prevSig.length, 22))),
              _kv(
                  'Curr signature',
                  _curSig.isEmpty
                      ? '—'
                      : _curSig.substring(0, min(_curSig.length, 22))),
            ]),
            const SizedBox(height: 12),

            // Candidate reranking table
            _section(
              'Candidate reranking  (GNN top-1: ${_lastGnnTop.isEmpty ? "—" : _lastGnnTop}  →  fused: ${_lastFused?.zone ?? "—"})',
              [
                if (_scores.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No correction yet — tap Scan & Correct.',
                        style: TextStyle(color: Colors.grey, fontSize: 12)),
                  )
                else ...[
                  Container(
                    color: Colors.grey.shade200,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: const Row(children: [
                      _Cell('room', 70, bold: true),
                      _Cell('GNN%', 46, bold: true),
                      _Cell('dist px', 52, bold: true),
                      _Cell('consist', 56, bold: true),
                      _Cell('score', 56, bold: true),
                      _Cell('✓', 20, bold: true),
                    ]),
                  ),
                  ..._scores.map((c) => Container(
                        padding: const EdgeInsets.symmetric(vertical: 5),
                        decoration: BoxDecoration(
                          color: c.chosen
                              ? Colors.green.withValues(alpha: 0.12)
                              : null,
                          border: Border(
                              bottom: BorderSide(color: Colors.grey.shade200)),
                        ),
                        child: Row(children: [
                          _Cell(c.zone, 70, bold: c.chosen),
                          _Cell('${(c.prob * 100).toStringAsFixed(0)}%', 46),
                          _Cell(
                              c.distPx == null
                                  ? 'n/a'
                                  : c.distPx!.toStringAsFixed(0),
                              52),
                          _Cell(
                              c.distPx == null
                                  ? '—'
                                  : c.consistency.toStringAsFixed(2),
                              56),
                          _Cell(c.score.toStringAsFixed(3), 56),
                          _Cell(c.chosen ? '✓' : '', 20),
                        ]),
                      )),
                  const SizedBox(height: 8),
                  if (_scores.every((c) => c.distPx == null))
                    const Text(
                      'GNN predicted a corridor/landmark (no door anchor), so '
                      'spatial reranking does not apply — used the GNN position. '
                      'Reranking kicks in when room candidates (e.g. 304/306) appear.',
                      style: TextStyle(fontSize: 11, color: Colors.deepOrange),
                    )
                  else
                    const Text(
                      'score = consistency × (probFloor + (1−probFloor)·GNN). '
                      'Spatial consistency (PDR→door) outweighs raw confidence, so '
                      'a low-confidence but spatially-correct room can win.',
                      style: TextStyle(fontSize: 11, color: Colors.black54),
                    ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title, List<Widget> children) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      );

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
                width: 140,
                child: Text(k, style: const TextStyle(fontSize: 12))),
            Expanded(
              child: Text(v,
                  style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'monospace')),
            ),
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
