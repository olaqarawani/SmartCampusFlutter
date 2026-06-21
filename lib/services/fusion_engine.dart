// services/fusion_engine.dart
//
// PDR ⊕ Wi-Fi/GNN sensor fusion (a lightweight complementary filter).
//
//   • PREDICTION  — PDR moves the position between Wi-Fi scans (onStep), using a
//                   MAP-ALIGNED heading and the per-axis image scale, so the
//                   marker moves the same way the user does.
//   • CORRECTION  — a Wi-Fi/GNN scan eases the position toward a room-door
//                   anchor (onGnnFix). PDR history + map geometry decide WHICH
//                   candidate room is most plausible, so a near-room GNN mistake
//                   (e.g. 304 vs 306) can be overridden even when the GNN is very
//                   confident in the wrong room.
//
// All positions are in floor-plan IMAGE PIXELS (same space as RoomPixels and
// the navigation path), so the fused result can be drawn directly.
//
// Heading convention: 0° = image-up, clockwise positive. The map-north offset
// is applied UPSTREAM (CompassService.mapHeadingDeg), so this engine receives a
// heading that already makes sense on the map.
//
// Two disambiguation modes:
//   • 2-D mode (heading trustworthy): score each candidate by distance from the
//     PDR-predicted (x,y).
//   • distance-only mode (heading uncalibrated): score each candidate by how
//     well its distance from the last anchor matches the PDR distance walked.
//     This resolves the 304-vs-306 case even without a calibrated compass.

import 'dart:math';

/// One GNN candidate room with its resolved door-anchor pixel (nullable).
class AnchorCandidate {
  final String zone; // e.g. "Room304"
  final double prob; // GNN probability (0..1)
  final double? px; // image-pixel door anchor X (null if zone has no anchor)
  final double? py; // image-pixel door anchor Y
  const AnchorCandidate(this.zone, this.prob, this.px, this.py);
}

/// Per-candidate scoring breakdown — surfaced for the reranking diagnostics so
/// the user can see exactly WHY a room was chosen.
class CandidateScore {
  final String zone;
  final double prob; // raw GNN probability
  final double? distPx; // PDR→door distance (2-D mode); null in distance-only
  final double consistency; // spatial-consistency term (0..1)
  final double routePrior; // soft route prior (≤1)
  final double dirPrior; // soft destination-direction prior (≤1)
  final double score; // final combined score
  final bool chosen;
  const CandidateScore({
    required this.zone,
    required this.prob,
    required this.distPx,
    required this.consistency,
    required this.routePrior,
    required this.dirPrior,
    required this.score,
    required this.chosen,
  });
}

class FusionResult {
  final double px;
  final double py;
  final String zone;
  final bool overrodeGnn; // true if PDR/geometry changed the GNN top-1 choice
  const FusionResult(this.px, this.py, this.zone, this.overrodeGnn);
}

class FusionEngine {
  // ── Calibration ──
  // Per-axis image scale (px per metre). The map is mildly anisotropic
  // (floor 2 ≈ 6.7 px/m on X, 7.375 px/m on Y), so X and Y are kept separate.
  double pixelsPerMeterX;
  double pixelsPerMeterY;

  // ── Tuning ──
  // Spatial tolerance for matching a candidate to the PDR estimate (~28 px ≈
  // 3.8 m). Grows slowly with PDR distance (we trust PDR a bit less the longer
  // it runs without a fix).
  final double anchorSigmaPx;
  final double sigmaGrowth;
  // Max fraction of the gap to a corrected anchor we close per fix (the UI
  // animation does the visual easing; this prevents a hard teleport).
  final double maxCorrectionGain;
  // GNN probability floor: even a 0%-confidence candidate keeps this fraction of
  // its spatial weight, so SPATIAL consistency — not raw confidence — decides
  // among nearby rooms. This is what lets a 1% top-5 room beat a 98% wrong
  // neighbour when PDR says the user is standing at the 1% room's door.
  final double probFloor;
  // Soft-prior weights (route geometry & destination direction). Kept low so
  // they only break near-ties; they can never zero out a candidate.
  final double routePriorWeight;
  final double dirPriorWeight;
  final double routeSigmaPx;

  FusionEngine({
    double pixelsPerMeter = 7.4,
    double? pixelsPerMeterX,
    double? pixelsPerMeterY,
    this.anchorSigmaPx = 26.0,
    this.sigmaGrowth = 0.08,
    this.maxCorrectionGain = 0.6,
    this.probFloor = 0.35,
    this.routePriorWeight = 0.3,
    this.dirPriorWeight = 0.2,
    this.routeSigmaPx = 45.0,
  })  : pixelsPerMeterX = pixelsPerMeterX ?? pixelsPerMeter,
        pixelsPerMeterY = pixelsPerMeterY ?? pixelsPerMeter;

  /// Back-compat convenience: set both axes to the same scale.
  set pixelsPerMeter(double v) {
    pixelsPerMeterX = v;
    pixelsPerMeterY = v;
  }

  // ── State ──
  double? px, py; // current fused position (image pixels)
  int floor = 0;
  double _lastAnchorPx = 0, _lastAnchorPy = 0; // last GNN-confirmed position
  double distSinceAnchor = 0; // PDR path length since last fix (pixels)
  double? lastHeadingDeg; // last map-heading actually applied (diagnostics)

  // Diagnostics from the most recent onGnnFix (per-candidate breakdown).
  List<CandidateScore> lastScores = const [];

  bool get hasFix => px != null;

  /// (Re)initialise the filter at a known position.
  void reset(
      {required double startPx,
      required double startPy,
      required int startFloor}) {
    px = startPx;
    py = startPy;
    floor = startFloor;
    _lastAnchorPx = startPx;
    _lastAnchorPy = startPy;
    distSinceAnchor = 0;
    lastScores = const [];
  }

  /// PREDICTION — advance the position by one footstep.
  /// [mapHeadingDeg] is already map-aligned (0 = image-up, clockwise). When null
  /// the heading is unknown → only accumulate scalar distance (used by the
  /// distance-only disambiguation in onGnnFix).
  void onStep({required double stepMeters, double? mapHeadingDeg}) {
    if (px == null) return;

    if (mapHeadingDeg != null) {
      lastHeadingDeg = mapHeadingDeg;
      final r = mapHeadingDeg * pi / 180.0;
      final dpx = stepMeters * pixelsPerMeterX * sin(r);
      final dpy = -stepMeters * pixelsPerMeterY * cos(r); // image-up is −y
      px = px! + dpx;
      py = py! + dpy;
      // Rotation preserves length, so this magnitude is correct even when the
      // map-north offset is only approximate — which is why distance-only mode
      // stays reliable while heading is uncalibrated.
      distSinceAnchor += sqrt(dpx * dpx + dpy * dpy);
    } else {
      distSinceAnchor += stepMeters * 0.5 * (pixelsPerMeterX + pixelsPerMeterY);
    }
  }

  /// CORRECTION — fuse a Wi-Fi/GNN scan. Returns the chosen room + position.
  ///
  /// [use2d]      — trust the heading-driven 2-D PDR estimate for candidate
  ///                selection (true once the map-north offset is set).
  /// [routePerpPx]— optional: perpendicular distance (px) from a point to the
  ///                active route, for the soft route prior.
  /// [destPx/Py]  — optional: destination door, for the soft direction prior.
  FusionResult onGnnFix({
    required List<AnchorCandidate> candidates,
    required int gnnFloor,
    required double confidence,
    double? gnnPx,
    double? gnnPy,
    bool use2d = true,
    double Function(double px, double py)? routePerpPx,
    double? destPx,
    double? destPy,
  }) {
    final gnnTop = _bestByProb(candidates);

    // Floor change → trust the GNN and hard-reset on the new floor.
    if (gnnFloor != floor) {
      final ax = gnnTop?.px ?? gnnPx ?? px ?? 0;
      final ay = gnnTop?.py ?? gnnPy ?? py ?? 0;
      floor = gnnFloor;
      px = ax;
      py = ay;
      _resetAnchor(ax, ay);
      lastScores = const [];
      return FusionResult(ax, ay, gnnTop?.zone ?? '', false);
    }

    final sigma = anchorSigmaPx + sigmaGrowth * distSinceAnchor;
    final canUse2d = use2d && px != null && py != null;

    final scores = <CandidateScore>[];
    AnchorCandidate? chosen;
    double bestScore = -1;
    for (final c in candidates) {
      // Record EVERY candidate so diagnostics can show the full top-5. Unanchored
      // zones (corridors / landmarks with no measured door pixel) can't take part
      // in spatial reranking, so they get a zero score but are still listed.
      if (c.px == null || c.py == null) {
        scores.add(CandidateScore(
          zone: c.zone,
          prob: c.prob,
          distPx: null,
          consistency: 0,
          routePrior: 1,
          dirPrior: 1,
          score: 0,
          chosen: false,
        ));
        continue;
      }

      double? distPx;
      final double d;
      if (canUse2d) {
        distPx = sqrt(pow(c.px! - px!, 2) + pow(c.py! - py!, 2)).toDouble();
        d = distPx;
      } else {
        // distance-only: does this room's offset from the last anchor match how
        // far PDR says we walked?
        final fromLast =
            sqrt(pow(c.px! - _lastAnchorPx, 2) + pow(c.py! - _lastAnchorPy, 2));
        d = (fromLast - distSinceAnchor).abs();
      }

      final consistency = exp(-(d * d) / (2 * sigma * sigma));
      // probTerm ∈ [probFloor, 1]: confidence is a mild prior, not a gate.
      final probTerm = probFloor + (1 - probFloor) * c.prob;

      // Soft route prior — gently favour candidates near the route corridor.
      double routePrior = 1.0;
      if (routePerpPx != null) {
        final rp = routePerpPx(c.px!, c.py!);
        final rc = exp(-(rp * rp) / (2 * routeSigmaPx * routeSigmaPx));
        routePrior = (1 - routePriorWeight) + routePriorWeight * rc;
      }

      // Soft destination-direction prior — gently favour candidates that lie in
      // the direction of travel toward the destination.
      double dirPrior = 1.0;
      if (destPx != null && destPy != null) {
        final ax = c.px! - _lastAnchorPx, ay = c.py! - _lastAnchorPy;
        final bx = destPx - _lastAnchorPx, by = destPy - _lastAnchorPy;
        final na = sqrt(ax * ax + ay * ay), nb = sqrt(bx * bx + by * by);
        if (na > 1e-6 && nb > 1e-6) {
          final cosT = ((ax * bx + ay * by) / (na * nb)).clamp(-1.0, 1.0);
          final dc = 0.5 * (1 + cosT); // 0 (opposite) .. 1 (same direction)
          dirPrior = (1 - dirPriorWeight) + dirPriorWeight * dc;
        }
      }

      final score = consistency * probTerm * routePrior * dirPrior;
      scores.add(CandidateScore(
        zone: c.zone,
        prob: c.prob,
        distPx: distPx,
        consistency: consistency,
        routePrior: routePrior,
        dirPrior: dirPrior,
        score: score,
        chosen: false,
      ));
      if (score > bestScore) {
        bestScore = score;
        chosen = c;
      }
    }

    // Flag the chosen candidate in the diagnostics list.
    if (chosen != null) {
      for (var i = 0; i < scores.length; i++) {
        if (scores[i].zone == chosen.zone) {
          final s = scores[i];
          scores[i] = CandidateScore(
            zone: s.zone,
            prob: s.prob,
            distPx: s.distPx,
            consistency: s.consistency,
            routePrior: s.routePrior,
            dirPrior: s.dirPrior,
            score: s.score,
            chosen: true,
          );
        }
      }
    }
    lastScores = scores;

    // No anchored candidate → fall back to GNN raw pixel / top-1.
    if (chosen == null || chosen.px == null || chosen.py == null) {
      // Mark the GNN top-1 as the displayed choice (it has no door anchor).
      if (gnnTop != null) {
        for (var i = 0; i < scores.length; i++) {
          if (scores[i].zone == gnnTop.zone) {
            final s = scores[i];
            scores[i] = CandidateScore(
              zone: s.zone,
              prob: s.prob,
              distPx: s.distPx,
              consistency: s.consistency,
              routePrior: s.routePrior,
              dirPrior: s.dirPrior,
              score: s.score,
              chosen: true,
            );
          }
        }
      }
      if (gnnPx != null && gnnPy != null) {
        _correctToward(gnnPx, gnnPy, confidence);
        _resetAnchor(px!, py!);
      }
      return FusionResult(
          px ?? gnnPx ?? 0, py ?? gnnPy ?? 0, gnnTop?.zone ?? '', false);
    }

    final overrode = gnnTop != null && chosen.zone != gnnTop.zone;
    _correctToward(chosen.px!, chosen.py!, confidence);
    _resetAnchor(chosen.px!, chosen.py!);
    return FusionResult(px!, py!, chosen.zone, overrode);
  }

  void _correctToward(double ax, double ay, double confidence) {
    if (px == null) {
      px = ax;
      py = ay;
      return;
    }
    final k = (0.35 + 0.4 * confidence).clamp(0.0, maxCorrectionGain);
    px = px! + k * (ax - px!);
    py = py! + k * (ay - py!);
  }

  void _resetAnchor(double ax, double ay) {
    _lastAnchorPx = ax;
    _lastAnchorPy = ay;
    distSinceAnchor = 0;
  }

  AnchorCandidate? _bestByProb(List<AnchorCandidate> cs) {
    AnchorCandidate? b;
    double bp = -1;
    for (final c in cs) {
      if (c.prob > bp) {
        bp = c.prob;
        b = c;
      }
    }
    return b;
  }
}
