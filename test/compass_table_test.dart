import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/services/compass_service.dart';

// Verifies the Test-13 8-direction calibration table is applied correctly —
// including a MIRRORED + non-linear compass — by the same interpolation that
// CompassService.mapHeadingDeg uses for the live arrow and PDR heading.
void main() {
  group('CompassService 8-direction calibration table', () {
    // A mirrored compass: facing map-UP reads 170° magnetic, RIGHT reads 80°,
    // DOWN reads 350°, LEFT reads 260° (magnetic DECREASES turning clockwise).
    const table = [
      (target: 0.0, measured: 170.0), // UP
      (target: 90.0, measured: 80.0), // RIGHT
      (target: 180.0, measured: 350.0), // DOWN
      (target: 270.0, measured: 260.0), // LEFT
    ];

    test('each captured direction maps back to its target', () {
      expect(CompassService.headingFromTable(170, table), closeTo(0, 0.5));
      expect(CompassService.headingFromTable(80, table), closeTo(90, 0.5));
      expect(CompassService.headingFromTable(350, table), closeTo(180, 0.5));
      expect(CompassService.headingFromTable(260, table), closeTo(270, 0.5));
    });

    test('interpolates between captured directions (NE)', () {
      // Magnetic 125 is halfway between UP(170) and RIGHT(80) → NE ≈ 45.
      expect(CompassService.headingFromTable(125, table), closeTo(45, 3));
    });

    test('a non-mirrored linear compass passes through with an offset', () {
      const linear = [
        (target: 0.0, measured: 30.0),
        (target: 90.0, measured: 120.0),
        (target: 180.0, measured: 210.0),
        (target: 270.0, measured: 300.0),
      ];
      // offset 30°: magnetic 60 → map 30, magnetic 150 → map 120.
      expect(CompassService.headingFromTable(60, linear), closeTo(30, 0.5));
      expect(CompassService.headingFromTable(150, linear), closeTo(120, 0.5));
    });
  });

  group('CompassService robust linear fit', () {
    // Circular |error| in degrees (handles the 359°/1° wrap).
    double circErr(double a, double b) => ((a - b + 540) % 360 - 180).abs();

    test('one mis-aimed capture does not corrupt the other directions', () {
      // A clean mirrored + linear compass: measured = (183 - target) mod 360.
      double meas(double t) => (183 - t + 360) % 360;
      const targets = <double>[0, 45, 90, 135, 180, 225, 270, 315];
      // Corrupt ONE direction (East) by a 50° mis-aim. With the OLD piecewise
      // interpolation this throws the East region far off; the robust fit must
      // reject it so every TRUE magnetic still maps to its true map heading.
      final corrupted = [
        for (final t in targets)
          (
            target: t,
            measured: t == 90 ? (meas(t) + 50) % 360 : meas(t),
          ),
      ];
      for (final t in targets) {
        expect(circErr(CompassService.headingFromTable(meas(t), corrupted), t) <= 6,
            isTrue,
            reason: 'direction $t° should map back within 6° despite the bad East capture');
      }
    });

    test("user's on-device screenshots: East no longer 48° off", () {
      // (true map direction, raw magnetic) read off the four phone screenshots.
      // The OLD piecewise table output 16/138/162 for N/E/S — East was 48° off.
      const table = [
        (target: 0.0, measured: 179.0), // North / map-up
        (target: 90.0, measured: 97.0), // East  / map-right
        (target: 180.0, measured: 3.0), // South / map-down
        (target: 270.0, measured: 244.0), // West / map-left (locally distorted)
      ];
      expect(circErr(CompassService.headingFromTable(179, table), 0) <= 12, isTrue);
      // The headline fix: East ~11° off instead of 48°.
      expect(circErr(CompassService.headingFromTable(97, table), 90) <= 15, isTrue);
      expect(circErr(CompassService.headingFromTable(3, table), 180) <= 12, isTrue);
    });
  });
}
