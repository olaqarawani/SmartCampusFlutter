import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/services/fusion_engine.dart';

// Floor-2 measured door anchors (from RoomPixels): 304=(235,280), 306=(235,221)
// → 59 px apart ≈ 8 m. These tests prove PDR overrides a near-room GNN mistake.
const room304 = (235.0, 280.0);
const room306 = (235.0, 221.0);

void main() {
  group('FusionEngine — near-room disambiguation (304 vs 306)', () {
    test('distance-only mode: walking ~8 m picks 306 even when GNN favours 304',
        () {
      final f = FusionEngine(pixelsPerMeter: 7.4);
      f.reset(startPx: room304.$1, startPy: room304.$2, startFloor: 2);

      // No heading (uncalibrated) → walk ~8 m (10 × 0.8 m), distance only.
      for (var i = 0; i < 10; i++) {
        f.onStep(stepMeters: 0.8); // no heading
      }

      final res = f.onGnnFix(
        candidates: const [
          AnchorCandidate('Room304', 0.50, 235, 280),
          AnchorCandidate('Room306', 0.35, 235, 221),
        ],
        gnnFloor: 2,
        confidence: 0.6,
        use2d: false, // heading uncalibrated → distance-only reranking
      );

      expect(res.zone, 'Room306',
          reason: 'Walked ~59 px from 304 → must resolve to 306.');
      expect(res.overrodeGnn, isTrue);
    });

    test('2-D mode: heading-calibrated walk upward picks 306', () {
      final f = FusionEngine(pixelsPerMeter: 7.4);
      f.reset(startPx: room304.$1, startPy: room304.$2, startFloor: 2);

      // Map heading 0 = image-up (−y), which is the 304→306 direction.
      for (var i = 0; i < 10; i++) {
        f.onStep(stepMeters: 0.8, mapHeadingDeg: 0);
      }
      // PDR should now sit near 306.
      expect(f.py!, lessThan(245));

      final res = f.onGnnFix(
        candidates: const [
          AnchorCandidate('Room304', 0.50, 235, 280),
          AnchorCandidate('Room306', 0.35, 235, 221),
        ],
        gnnFloor: 2,
        confidence: 0.6,
        use2d: true,
      );
      expect(res.zone, 'Room306');
      expect(res.overrodeGnn, isTrue);
    });

    test('confidence is NOT trusted blindly: 1% room at the door beats 98% room',
        () {
      // The user's worst case: GNN is 98% sure of the WRONG neighbour and only
      // 1% on the correct room — but PDR puts us at the correct room's door.
      final f = FusionEngine(pixelsPerMeter: 7.4);
      f.reset(startPx: room304.$1, startPy: room304.$2, startFloor: 2);
      for (var i = 0; i < 10; i++) {
        f.onStep(stepMeters: 0.8, mapHeadingDeg: 0); // walk up to 306's door
      }

      final res = f.onGnnFix(
        candidates: const [
          AnchorCandidate('Room304', 0.98, 235, 280), // confident & WRONG
          AnchorCandidate('Room306', 0.01, 235, 221), // unsure & RIGHT
        ],
        gnnFloor: 2,
        confidence: 0.98,
        use2d: true,
      );
      expect(res.zone, 'Room306',
          reason: 'Spatial consistency must outweigh a 98% vs 1% gap.');
      expect(res.overrodeGnn, isTrue);
    });

    test('stationary: GNN top-1 (304) is kept when PDR has not moved', () {
      final f = FusionEngine(pixelsPerMeter: 7.4);
      f.reset(startPx: room304.$1, startPy: room304.$2, startFloor: 2);

      final res = f.onGnnFix(
        candidates: const [
          AnchorCandidate('Room304', 0.55, 235, 280),
          AnchorCandidate('Room306', 0.30, 235, 221),
        ],
        gnnFloor: 2,
        confidence: 0.6,
        use2d: true,
      );
      expect(res.zone, 'Room304');
      expect(res.overrodeGnn, isFalse);
    });

    test('correction eases toward the anchor (no hard teleport)', () {
      final f = FusionEngine(pixelsPerMeter: 7.4, maxCorrectionGain: 0.6);
      f.reset(startPx: room304.$1, startPy: room304.$2, startFloor: 2);
      for (var i = 0; i < 10; i++) {
        f.onStep(stepMeters: 0.8, mapHeadingDeg: 0);
      }
      final beforePy = f.py!;
      f.onGnnFix(
        candidates: const [AnchorCandidate('Room306', 0.6, 235, 221)],
        gnnFloor: 2,
        confidence: 0.6,
        use2d: true,
      );
      // The correction moves the position CLOSER to the 306 anchor (221),
      // without snapping exactly onto it (UI animation does the visual easing).
      expect((f.py! - 221).abs(), lessThanOrEqualTo((beforePy - 221).abs()));
      expect((f.px! - 235).abs(), lessThan(20));
    });

    test('floor change hard-resets to the new-floor anchor', () {
      final f = FusionEngine(pixelsPerMeter: 7.4);
      f.reset(startPx: room304.$1, startPy: room304.$2, startFloor: 2);
      final res = f.onGnnFix(
        candidates: const [AnchorCandidate('Room406', 0.7, 263, 206)],
        gnnFloor: 3,
        confidence: 0.7,
        use2d: true,
      );
      expect(res.zone, 'Room406');
      expect(f.floor, 3);
      expect(f.px, 263);
      expect(f.py, 206);
    });
  });

  group('FusionEngine — per-axis pixel scaling', () {
    test('a 1 m step moves the marker by the axis-correct pixel amount', () {
      // Floor 2 is anisotropic: X ≈ 6.7 px/m, Y ≈ 7.375 px/m.
      final f = FusionEngine(pixelsPerMeterX: 6.7, pixelsPerMeterY: 7.375);
      f.reset(startPx: 100, startPy: 100, startFloor: 2);

      // East (map heading 90°): only +X by the X scale.
      f.onStep(stepMeters: 1.0, mapHeadingDeg: 90);
      expect(f.px!, closeTo(106.7, 0.01));
      expect(f.py!, closeTo(100.0, 0.01));

      // Up (map heading 0°): only −Y by the Y scale.
      f.onStep(stepMeters: 1.0, mapHeadingDeg: 0);
      expect(f.px!, closeTo(106.7, 0.01));
      expect(f.py!, closeTo(92.625, 0.01));
    });

    test('no heading → no 2-D movement, only distance accumulates', () {
      final f = FusionEngine(pixelsPerMeter: 7.4);
      f.reset(startPx: 100, startPy: 100, startFloor: 2);
      f.onStep(stepMeters: 1.0); // heading unknown
      expect(f.px, 100);
      expect(f.py, 100);
      expect(f.distSinceAnchor, greaterThan(0));
    });
  });
}
