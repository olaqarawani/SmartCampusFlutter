import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/services/walkable_graph.dart';
import 'package:smart_campus_app/config/map_calibration.dart';

// Verifies the TYPED corridor classifier on the REAL bundled floor-2 graph.
// The graph is authored in the OLD ~340-px space and bridged to the new
// 1041×2160 image at load (MapCalibration.oldPixelToNew), so the reference
// points below are given in OLD space and mapped through the SAME bridge.
//   • vertical corridor at old x≈225, horizontal at old y≈394, junction J_F2.
void main() {
  late WalkableGraph g;
  // New-image floor-2 scale (per-axis avg) — same as the provider's _applyFloorScale.
  final sc = MapCalibration.pxPerMeter(2);
  final pxPerM = 0.5 * (sc.$1 + sc.$2);
  // Old-space reference points → new space via the app's bridge.
  final vert = MapCalibration.oldPixelToNew(225, 300, 2); // on the vertical corridor
  final horz = MapCalibration.oldPixelToNew(120, 394, 2); // on the horizontal corridor
  final junc = MapCalibration.oldPixelToNew(225, 394, 2); // the J_F2 crossing
  final off = MapCalibration.oldPixelToNew(175, 300, 2); // ~50 old-px off the corridor

  setUpAll(() {
    final raw = File('assets/graphs/pixel_graph.json').readAsStringSync();
    g = WalkableGraph.instance;
    g.loadFromJson(jsonDecode(raw) as Map<String, dynamic>);
  });

  test('point on the vertical corridor → vertical axis, not a junction', () {
    final c = g.corridorContext(vert.$1, vert.$2, 2, pxPerM);
    expect(c.axis, CorridorAxis.vertical);
    expect(c.nearJunction, isFalse);
    expect(c.distPx, lessThan(2 * pxPerM));
  });

  test('point on the horizontal corridor → horizontal axis', () {
    final c = g.corridorContext(horz.$1, horz.$2, 2, pxPerM);
    expect(c.axis, CorridorAxis.horizontal);
    expect(c.nearJunction, isFalse);
  });

  test('the corridor crossing → junction, axis free (none)', () {
    final c = g.corridorContext(junc.$1, junc.$2, 2, pxPerM);
    expect(c.nearJunction, isTrue);
    expect(c.axis, CorridorAxis.none); // ambiguous → movement stays free
  });

  test('~50 px off the corridor → open area (axis none, no over-snap)', () {
    final c = g.corridorContext(off.$1, off.$2, 2, pxPerM);
    expect(c.axis, CorridorAxis.none);
    expect(c.distPx, greaterThan(2 * pxPerM));
  });

  test('advanceAlongGraph: RAIL movement stays ON an edge and advances', () {
    // Start on the vertical corridor, face "up" (heading 0 = toward smaller y),
    // advance ~40 px.
    final np = g.advanceAlongGraph(vert.$1, vert.$2, 2, 0, 40);
    expect(np, isNotNull);
    // Result is still EXACTLY on a walkable edge (can never be in a wall).
    final near = g.nearestPoint(np!.x, np.y, 2)!;
    expect(near.distPx, lessThan(3));
    // And it actually moved up the corridor (smaller y).
    expect(np.y, lessThan(vert.$2 - 10));
  });

  test('advanceAlongGraph: off-edge start is pulled onto the graph', () {
    // Start 50 px off any corridor; one rail step must land back on an edge.
    final np = g.advanceAlongGraph(off.$1, off.$2, 2, 0, 40);
    expect(np, isNotNull);
    final near = g.nearestPoint(np!.x, np.y, 2)!;
    expect(near.distPx, lessThan(3));
  });

  // Stair landing helpers that drive the immediate landing→floor transition.
  test('stair landing: landingOf / landingHere / stairTypeAt on the real graph',
      () {
    for (final name in ['MS', 'EM']) {
      final L = g.landingOf(name, 1); // F1 has up+down for every stair
      expect(L, isNotNull, reason: '$name landing missing on F1');
      // At the landing, landingHere resolves the same stair name.
      final lh = g.landingHere(L!.x, L.y, 1, 40);
      expect(lh, isNotNull);
      expect(lh!.stair, name);
      // The nearest stair-flight type at the landing is a stair node.
      final st = g.stairTypeAt(L.x, L.y, 1, 40);
      expect(st, anyOf('stair_landing', 'stair_up', 'stair_down'));
    }
    // 8 m away from the MS landing → no landing hit (transition stays tied to it).
    final L = g.landingOf('MS', 1)!;
    final pxPerM = 0.5 *
        (MapCalibration.pxPerMeter(1).$1 + MapCalibration.pxPerMeter(1).$2);
    expect(g.landingHere(L.x + 8 * pxPerM, L.y, 1, 1.0 * pxPerM), isNull);
  });

  // After a stair transition the marker seats on the 2nd-segment flight of the
  // new floor (the exit flight), not the landing.
  test('stairExitNode returns the exit-flight node on the target floor', () {
    // Going UP into F2 → arrive via the DOWN-flight on F2.
    final up = g.stairExitNode('MS', 2, true);
    expect(up, isNotNull);
    // Going DOWN into F2 → arrive via the UP-flight on F2.
    final dn = g.stairExitNode('MS', 2, false);
    expect(dn, isNotNull);
    // The two exit flights are distinct points (up vs down side of the well).
    expect(up!.x != dn!.x || up.y != dn.y, isTrue);
  });

  // Junction-HOLD foundation: nearestJunctionNode + branchesAt + bearingToNode.
  test('nearestJunctionNode: finds the J_F2 crossing with degree ≥ 3', () {
    final j = g.nearestJunctionNode(junc.$1, junc.$2, 2, 4 * pxPerM);
    expect(j, isNotNull, reason: 'a junction must exist at the J_F2 crossing');
    expect(j!.distPx, lessThan(3 * pxPerM));
    expect(j.degree, greaterThanOrEqualTo(3)); // a real choice of direction
    expect(j.index, greaterThanOrEqualTo(0));
  });

  test('junctionCount: only REAL intersections qualify (few per floor, not every '
      'corridor/door node)', () {
    for (var f = 0; f <= 4; f++) {
      final n = g.junctionCount(f);
      // A floor has a handful of real crossings — not zero (the hold must still
      // work) and not dozens (corridor/door-stub nodes must NOT count).
      expect(n, greaterThanOrEqualTo(1), reason: 'floor $f has no junctions');
      expect(n, lessThanOrEqualTo(20),
          reason: 'floor $f flags $n junctions — too many (corridor nodes leaking)');
    }
  });

  test('branchesAt: lists one valid bearing per non-door branch; back-branch '
      'exclusion removes the arrival branch', () {
    final j = g.nearestJunctionNode(junc.$1, junc.$2, 2, 4 * pxPerM)!;
    final all = g.branchesAt(2, j.index);
    expect(all.length, j.degree);
    for (final b in all) {
      expect(b.bearingDeg, inInclusiveRange(0.0, 360.0));
    }
    // Excluding a 60° cone around the FIRST branch's bearing must drop at least
    // that branch → fewer candidates than the full set.
    final back = all.first.bearingDeg;
    final fwd = g.branchesAt(2, j.index, backBearingDeg: back, backExcludeDeg: 60);
    expect(fwd.length, lessThan(all.length));
    for (final b in fwd) {
      expect(
          (b.bearingDeg - back).abs() % 360 > 60 &&
              (b.bearingDeg - back).abs() % 360 < 300,
          isTrue);
    }
  });

  test('bearingToNode is consistent with branchesAt bearings', () {
    final j = g.nearestJunctionNode(junc.$1, junc.$2, 2, 4 * pxPerM)!;
    final all = g.branchesAt(2, j.index);
    for (final b in all) {
      expect(g.bearingToNode(2, j.index, b.toIndex), closeTo(b.bearingDeg, 0.01));
    }
  });

  // CRITICAL: the junction-hold RELEASE must replay the bank down the CONFIRMED
  // branch — never an arbitrary incident edge. advanceFromNodeAlongBranch seeds
  // the walk by branch index (the bearing-only advanceAlongGraph is ambiguous at
  // a vertex). Verify EVERY branch of a real degree-≥3 junction goes its own way.
  test('advanceFromNodeAlongBranch releases down the CONFIRMED branch', () {
    final j = g.nearestJunctionNode(junc.$1, junc.$2, 2, 4 * pxPerM)!;
    final branches = g.branchesAt(2, j.index);
    expect(branches.length, greaterThanOrEqualTo(3));
    for (final b in branches) {
      final np = g.advanceFromNodeAlongBranch(2, j.index, b.toIndex, 8.0);
      expect(np, isNotNull);
      // Direction of the result from the node must match THIS branch's bearing.
      final rb = (atan2(np!.x - j.x, -(np.y - j.y)) * 180 / pi % 360 + 360) % 360;
      var diff = (rb - b.bearingDeg).abs() % 360;
      if (diff > 180) diff = 360 - diff;
      expect(diff, lessThan(5.0),
          reason: 'release must follow branch ${b.toIndex} '
              '(bearing ${b.bearingDeg.toStringAsFixed(0)}°), got ${rb.toStringAsFixed(0)}°');
    }
  });

  test('nearestJunctionNode: a plain mid-corridor point finds none nearby', () {
    final j = g.nearestJunctionNode(vert.$1, vert.$2, 2, 0.5 * pxPerM);
    expect(j, isNull,
        reason: 'no intersection within 0.5 m of a plain corridor point');
  });

  // Floor-transition reseat guarantee: EVERY floor must have BOTH a stairs and an
  // elevator transition node, so on a floor change the marker ALWAYS reseats onto
  // the matching transition KIND and NEVER falls back to the GNN room/pixel — and
  // nearestTransitionPoint, by construction, can NEVER return a prayer/bathroom
  // POI (which are type 'landmark'). Locks the F4 "marker at the prayer room" bug.
  test('every floor has stairs + elevator transition points for the reseat', () {
    for (var f = 0; f <= 4; f++) {
      final stairs = g.nearestTransitionPoint(500, 1000, f, elevator: false);
      final elevator = g.nearestTransitionPoint(500, 1000, f, elevator: true);
      expect(stairs, isNotNull,
          reason: 'floor $f has no stairs transition node → a stairs floor '
              'change there would fall back to the GNN room (the F4 bug)');
      expect(elevator, isNotNull,
          reason: 'floor $f has no elevator transition node → an elevator floor '
              'change there would fall back to the GNN room (the F4 bug)');
    }
  });

  // Snap-to-rail keeps the marker on a walkable edge after a Wi-Fi fix / seed.
  test('nearestRailPoint snaps onto a non-door walkable edge', () {
    // On the vertical corridor → snaps to ~itself (a corridor edge).
    final r = g.nearestRailPoint(vert.$1, vert.$2, 2);
    expect(r, isNotNull);
    expect(r!.distPx, lessThan(3));
    // 50 px off the corridor still resolves to a rail point (never null on a
    // floor that has a graph).
    final r2 = g.nearestRailPoint(off.$1, off.$2, 2);
    expect(r2, isNotNull);
  });
}
