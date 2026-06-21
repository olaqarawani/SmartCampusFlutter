import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/providers/navigation_provider.dart';
import 'package:smart_campus_app/services/walkable_graph.dart';

// Verifies the ARROW display smoother (Round-1 arrow stability). It is fully
// decoupled from movement: deadband kills standing-still micro-jitter, a
// circular EMA follows real turns, and a spike-hold rejects a transient
// magnetic spike yet follows a sustained turn without stuttering.
void main() {
  double circErr(double a, double b) => ((a - b + 540) % 360 - 180).abs();

  group('NavigationNotifier.smoothDisplayHeading', () {
    test('first sample initialises to the target', () {
      final r = NavigationNotifier.smoothDisplayHeading(
          current: null, target: 123, jumpTicks: 0);
      expect(r.heading, closeTo(123, 0.001));
      expect(r.jumpTicks, 0);
    });

    test('sub-deadband jitter is ignored (arrow holds still)', () {
      // Standing still, the compass wobbles ±2° → the arrow must NOT move.
      final r = NavigationNotifier.smoothDisplayHeading(
          current: 100, target: 102, jumpTicks: 0);
      expect(r.heading, 100);
    });

    test('small change uses the EMA (within the slew cap)', () {
      final r = NavigationNotifier.smoothDisplayHeading(
          current: 100, target: 120, jumpTicks: 0);
      expect(r.heading, closeTo(106, 0.5)); // 100 + 0.30*20 = 106 (< 10° cap)
      expect(r.jumpTicks, 0);
    });

    test('a big change is slew-capped so the arrow never jumps', () {
      // delta 40 → EMA would be 12°, but the per-tick cap (10°) limits it.
      final r = NavigationNotifier.smoothDisplayHeading(
          current: 100, target: 140, jumpTicks: 0);
      expect(r.heading, closeTo(110, 0.001)); // exactly +10° (the cap)
    });

    test('EMA takes the shortest circular path across 0°', () {
      // target 350, current 10 → shortest delta −20 → 10 + 0.30*(−20) = 4.
      final r = NavigationNotifier.smoothDisplayHeading(
          current: 10, target: 350, jumpTicks: 0);
      expect(circErr(r.heading, 4), lessThan(0.5));
    });

    test('a single >50° spike is HELD one tick, then rejected if transient', () {
      final h1 = NavigationNotifier.smoothDisplayHeading(
          current: 90, target: 200, jumpTicks: 0);
      expect(h1.heading, 90); // held, arrow does not jump
      expect(h1.jumpTicks, 1);
      // Next tick the spike is gone (compass back near 90) → still 90, reset.
      final h2 = NavigationNotifier.smoothDisplayHeading(
          current: h1.heading, target: 92, jumpTicks: h1.jumpTicks);
      expect(h2.heading, 90);
      expect(h2.jumpTicks, 0);
    });

    test('a sustained big turn is followed after the hold, without re-holding',
        () {
      final a = NavigationNotifier.smoothDisplayHeading(
          current: 0, target: 90, jumpTicks: 0);
      expect(a.heading, 0); // tick1: held
      expect(a.jumpTicks, 1);
      final b = NavigationNotifier.smoothDisplayHeading(
          current: a.heading, target: 90, jumpTicks: a.jumpTicks);
      expect(b.heading, closeTo(10, 0.5)); // tick2: committed, slew-capped +10°
      expect(b.jumpTicks, greaterThan(0));
      final c = NavigationNotifier.smoothDisplayHeading(
          current: b.heading, target: 90, jumpTicks: b.jumpTicks);
      expect(c.heading, greaterThan(b.heading)); // tick3: keeps easing, no stutter
    });
  });

  group('NavigationNotifier.corridorAlongSign', () {
    // Forward direction along a corridor from the compass heading. Image frame:
    // 0°=up, 90°=right; vertical corridor follows the y-part, horizontal the x.
    test('vertical corridor: facing up → −1 (−y), facing down → +1 (+y)', () {
      expect(
          NavigationNotifier.corridorAlongSign(CorridorAxis.vertical, 0), -1.0);
      expect(NavigationNotifier.corridorAlongSign(CorridorAxis.vertical, 180),
          1.0);
    });

    test('horizontal corridor: facing right → +1 (+x), facing left → −1', () {
      expect(NavigationNotifier.corridorAlongSign(CorridorAxis.horizontal, 90),
          1.0);
      expect(NavigationNotifier.corridorAlongSign(CorridorAxis.horizontal, 270),
          -1.0);
    });

    test('heading ≈ perpendicular to the axis → 0 (caller keeps last dir)', () {
      // Facing right (90°) is perpendicular to a vertical corridor.
      expect(
          NavigationNotifier.corridorAlongSign(CorridorAxis.vertical, 90), 0.0);
    });

    test('a moderate heading error still resolves a clear direction', () {
      // Walking up a vertical corridor but compass reads 40° off → still −1 (up).
      expect(
          NavigationNotifier.corridorAlongSign(CorridorAxis.vertical, 40), -1.0);
    });
  });

  group('NavigationNotifier.axisAlignment (open-area gate)', () {
    // Alignment = |heading projected onto the axis|; the axis-assist engages
    // only at ≥ 0.7 (≈ within 45°), so off-axis / cross movement in open/wide
    // halls is never forced onto a corridor axis.
    test('walking straight along the axis → ~1 (assist engages)', () {
      expect(NavigationNotifier.axisAlignment(CorridorAxis.vertical, 0),
          closeTo(1.0, 1e-9));
      expect(NavigationNotifier.axisAlignment(CorridorAxis.horizontal, 90),
          closeTo(1.0, 1e-9));
    });

    test('perpendicular / cross movement → ~0 (assist stays OFF → free)', () {
      expect(NavigationNotifier.axisAlignment(CorridorAxis.vertical, 90),
          closeTo(0.0, 1e-9));
      expect(NavigationNotifier.axisAlignment(CorridorAxis.horizontal, 0),
          closeTo(0.0, 1e-9));
    });

    test('diagonal 50° is below the 0.7 lock threshold → free movement', () {
      expect(NavigationNotifier.axisAlignment(CorridorAxis.vertical, 50),
          lessThan(0.7));
    });

    test('mild 25° off-axis is above threshold → assist engages', () {
      expect(NavigationNotifier.axisAlignment(CorridorAxis.vertical, 25),
          greaterThan(0.7));
    });

    test('no axis / no heading → 0', () {
      expect(NavigationNotifier.axisAlignment(CorridorAxis.none, 0), 0.0);
      expect(NavigationNotifier.axisAlignment(CorridorAxis.vertical, null), 0.0);
    });
  });
}
