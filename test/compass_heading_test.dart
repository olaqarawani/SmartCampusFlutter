import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/services/compass_service.dart';

// Proves the device-orientation handling of CompassService.computeHeadingFromSensors.
//
// World frame (Android getRotationMatrix): X=East, Y=North, Z=Up.
// Earth's field points North + down → m_world = (0, +1, −1) (unit Bh=Bv=1).
// The accelerometer reads +g OPPOSITE to gravity (the normal force) → it points
// toward world Up; so a_device is +g along whatever device axis is "up".
//
// Asserted convention: heading 0 = magnetic North, CLOCKWISE (90 E, 180 S, 270 W).
// "Forward" = device +Y (top edge) when FLAT, device −Z (back/camera) when UPRIGHT.
// The m_device / a_device vectors below are derived by rotating the world vectors
// into each device pose (see the per-test comments) — no values are guessed.
void main() {
  double hdg(double ax, double ay, double az, double mx, double my, double mz) =>
      CompassService.computeHeadingFromSensors(ax, ay, az, mx, my, mz).heading;
  String md(double ax, double ay, double az, double mx, double my, double mz) =>
      CompassService.computeHeadingFromSensors(ax, ay, az, mx, my, mz).mode;

  // circular |error| < tol°
  void expectHeading(double got, double want, {double tol = 2.0}) {
    final d = (((got - want) + 540) % 360) - 180;
    expect(d.abs(), lessThan(tol), reason: 'heading $got°, expected $want°');
  }

  group('FLAT (screen up): forward = device +Y (top edge), a=(0,0,1)', () {
    test('top→North = 0°', () => expectHeading(hdg(0, 0, 1, 0, 1, -1), 0));
    test('top→East  = 90°', () => expectHeading(hdg(0, 0, 1, -1, 0, -1), 90));
    test('top→South = 180°', () => expectHeading(hdg(0, 0, 1, 0, -1, -1), 180));
    test('top→West  = 270°', () => expectHeading(hdg(0, 0, 1, 1, 0, -1), 270));
    test('mode=flat', () => expect(md(0, 0, 1, 0, 1, -1), 'flat'));
  });

  group('UPRIGHT (portrait): forward = device −Z (back/camera), a=(0,1,0)', () {
    test('back→North = 0°', () => expectHeading(hdg(0, 1, 0, 0, -1, -1), 0));
    test('back→East  = 90°', () => expectHeading(hdg(0, 1, 0, -1, -1, 0), 90));
    test('back→South = 180°', () => expectHeading(hdg(0, 1, 0, 0, -1, 1), 180));
    test('back→West  = 270°', () => expectHeading(hdg(0, 1, 0, 1, -1, 0), 270));
    test('mode=upright', () => expect(md(0, 1, 0, 0, -1, -1), 'upright'));
  });

  test('flat & upright agree for the SAME physical direction (North)', () {
    expectHeading(hdg(0, 0, 1, 0, 1, -1), hdg(0, 1, 0, 0, -1, -1));
  });

  test('pitch/tilt does NOT flip heading: a North-facing phone tilted from '
      'flat→upright stays ~0° at every angle (incl. the mode switch ~45°)', () {
    for (final deg in [5, 20, 40, 44, 46, 60, 80, 89]) {
      final t = deg * pi / 180.0;
      // gravity reaction as the phone tilts forward about device-X (East):
      final ax = 0.0, ay = sin(t), az = cos(t);
      // field rotated into the same tilted device frame:
      final mx = 0.0, my = cos(t) - sin(t), mz = -(sin(t) + cos(t));
      expectHeading(hdg(ax, ay, az, mx, my, mz), 0, tol: 3.0);
    }
  });

  test('degenerate sample (zero accel) → NaN, never a wrong heading', () {
    expect(CompassService.computeHeadingFromSensors(0, 0, 0, 0, 1, -1).heading.isNaN,
        isTrue);
  });

  // Map-north offset for THIS building = 90° (map "up" is 90° CW of magnetic
  // north). mapHeading = normalize(magnetic − 90). Verify it maps the user's
  // on-device magnetic readings to the directions they marked in red (≤12° tol
  // = magnetometer noise + hand-drawn arrow). The 4th direction (south) is
  // fixed by the SAME uniform offset — no extra tweak.
  test('map-north 90°: magnetic 85°→up, 186°→right, 351°→left, 265°→down', () {
    double mapHeading(double mag) => (((mag - 90.0) % 360) + 360) % 360;
    expectHeading(mapHeading(85), 0, tol: 12); // up / north
    expectHeading(mapHeading(186), 90, tol: 12); // right / east
    expectHeading(mapHeading(351), 270, tol: 12); // left / west
    expectHeading(mapHeading(265), 180, tol: 12); // down / south (4th, auto)
  });

  // The user's REAL on-device Test-14 data proves a NON-LINEAR (soft-iron)
  // compass: a single offset (Test 10) left up to 37° error. A FULL 8-direction
  // table (Test 13) with PIECEWISE correction maps each distorted reading back
  // to its true direction. (target map-dir, measured raw magnetic).
  test('non-linear compass: full 8-dir table → piecewise fixes every direction', () {
    final table = <({double target, double measured})>[
      (target: 0, measured: 86),
      (target: 45, measured: 127),
      (target: 90, measured: 191),
      (target: 135, measured: 199),
      (target: 180, measured: 282),
      (target: 225, measured: 340),
      (target: 270, measured: 0),
      (target: 315, measured: 60),
    ];
    for (final p in table) {
      expectHeading(
          CompassService.headingFromTable(p.measured, table), p.target,
          tol: 3);
    }
  });
}
