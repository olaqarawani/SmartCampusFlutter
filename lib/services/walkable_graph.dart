// services/walkable_graph.dart
//
// Client-side copy of the server's A* navigation graph (`pixel_graph.json`),
// used for MAP-MATCHING: the free PDR position is projected onto the nearest
// walkable EDGE so the marker cannot drift through walls, while still moving
// freely ALONG corridors. This uses the WHOLE graph (every corridor), not just
// the currently planned route — the route stays guidance-only.
//
// All coordinates here are floor-plan IMAGE PIXELS (same space as RoomPixels,
// the marker, and the path), so projection is a direct 2-D operation.

import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import '../config/map_calibration.dart';

/// Orientation of a corridor (and of a corridor-aligned movement axis).
/// `none` = open area / ambiguous / diagonal — no single axis to follow.
enum CorridorAxis { none, horizontal, vertical }

class _Seg {
  final double ax, ay, bx, by;
  final CorridorAxis axis; // geometric orientation (diagonal ⇒ none)
  final bool isCorridor; // both endpoints corridor/junction (not a door/landmark stub)
  final bool isDoor; // either endpoint is a room-door node (a door stub)
  const _Seg(this.ax, this.ay, this.bx, this.by, this.axis, this.isCorridor,
      this.isDoor);
}

class _Node {
  final double px, py;
  final int floor;
  final String label;
  final String type;
  const _Node(this.px, this.py, this.floor, this.label, this.type);
}

class WalkableGraph {
  WalkableGraph._();
  static final WalkableGraph instance = WalkableGraph._();

  static const String _asset = 'assets/graphs/pixel_graph.json';

  final Map<int, List<_Seg>> _segByFloor = {};
  final Map<int, List<_Node>> _nodesByFloor = {};
  // Node adjacency per floor: index → neighbour indices in _nodesByFloor[floor].
  // Drives edge-following movement (advanceAlongGraph).
  final Map<int, List<List<int>>> _adjByFloor = {};
  bool _loaded = false;
  bool _loading = false;

  bool get loaded => _loaded;
  bool hasFloor(int floor) => (_segByFloor[floor]?.isNotEmpty ?? false);

  /// Loads + parses the bundled graph once (idempotent, safe to call often).
  Future<void> ensureLoaded() async {
    if (_loaded || _loading) return;
    _loading = true;
    try {
      final raw = await rootBundle.loadString(_asset);
      _parse(jsonDecode(raw) as Map<String, dynamic>);
      _loaded = true;
      debugPrint('[WalkableGraph] loaded '
          '${_segByFloor.values.fold(0, (s, l) => s + l.length)} edges across '
          '${_segByFloor.length} floors');
    } catch (e) {
      debugPrint('[WalkableGraph] load failed: $e');
    } finally {
      _loading = false;
    }
  }

  /// Test-only: load a decoded graph map directly (bypasses the asset bundle so
  /// `corridorContext` / `nearestPoint` can be unit-tested without Flutter).
  @visibleForTesting
  void loadFromJson(Map<String, dynamic> j) {
    _segByFloor.clear();
    _nodesByFloor.clear();
    _adjByFloor.clear();
    _parse(j);
    _loaded = true;
  }

  void _parse(Map<String, dynamic> j) {
    final nodes = <String, _Node>{};
    final idIndex = <String, int>{}; // id → index within its floor's node list
    for (final n in (j['nodes'] as List? ?? const [])) {
      final m = n as Map<String, dynamic>;
      final id = m['id'] as String?;
      if (id == null) continue;
      final fl = (m['floor'] as num).toInt();
      // Bridge the old-space graph pixels onto the new 1041×2160 image space.
      final np = MapCalibration.oldPixelToNew(
          (m['px'] as num).toDouble(), (m['py'] as num).toDouble(), fl);
      final node = _Node(
        np.$1,
        np.$2,
        fl,
        (m['label'] ?? '').toString(),
        (m['type'] ?? '').toString(),
      );
      nodes[id] = node;
      final list = _nodesByFloor.putIfAbsent(node.floor, () => []);
      idIndex[id] = list.length;
      list.add(node);
    }
    // Adjacency list per floor (sized to that floor's node count).
    _nodesByFloor.forEach((f, list) {
      _adjByFloor[f] = List.generate(list.length, (_) => <int>[]);
    });

    for (final e in (j['edges'] as List? ?? const [])) {
      final m = e as Map<String, dynamic>;
      final ida = m['a'], idb = m['b'];
      final a = nodes[ida];
      final b = nodes[idb];
      if (a == null || b == null) continue;
      if (a.floor != b.floor) continue; // 2-D matching is per-floor
      final axis = _segAxis(a.px, a.py, b.px, b.py);
      final isCorr = _isCorridorType(a.type) && _isCorridorType(b.type);
      final isDoorStub = a.type == 'door' || b.type == 'door';
      _segByFloor
          .putIfAbsent(a.floor, () => [])
          .add(_Seg(a.px, a.py, b.px, b.py, axis, isCorr, isDoorStub));
      final ia = idIndex[ida], ib = idIndex[idb];
      if (ia != null && ib != null) {
        _adjByFloor[a.floor]![ia].add(ib);
        _adjByFloor[a.floor]![ib].add(ia);
      }
    }
  }

  /// Edge-following movement: advance [stepPx] pixels FROM (x,y) ALONG the
  /// navigation-graph edges, in the direction of [headingDeg], hopping onto the
  /// best-matching edge at each node. The result is always exactly ON an edge,
  /// so the marker can never leave a walkable corridor/connector, and a noisy
  /// compass only affects WHICH edge is taken at a junction — not the position.
  /// Returns null if the floor has no graph (caller falls back to free PDR).
  ({double x, double y})? advanceAlongGraph(
      double x, double y, int floor, double headingDeg, double stepPx) {
    final nodes = _nodesByFloor[floor];
    final adj = _adjByFloor[floor];
    if (nodes == null || adj == null || nodes.isEmpty || stepPx <= 0) {
      return null;
    }
    // 1) Nearest edge (i—j) to (x,y) + the foot-of-perpendicular.
    var bestD = double.infinity;
    var bi = -1, bj = -1;
    var fx = x, fy = y;
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].type == 'door') continue; // never rail onto a room-door stub
      for (final jn in adj[i]) {
        if (jn <= i) continue; // each undirected edge once
        if (nodes[jn].type == 'door') continue; // skip corridor→door connectors
        final ax = nodes[i].px, ay = nodes[i].py;
        final bx = nodes[jn].px, by = nodes[jn].py;
        final dx = bx - ax, dy = by - ay;
        final len2 = dx * dx + dy * dy;
        final t = len2 > 0
            ? (((x - ax) * dx + (y - ay) * dy) / len2).clamp(0.0, 1.0)
            : 0.0;
        final px = ax + t * dx, py = ay + t * dy;
        final d = (px - x) * (px - x) + (py - y) * (py - y);
        if (d < bestD) {
          bestD = d;
          bi = i;
          bj = jn;
          fx = px;
          fy = py;
        }
      }
    }
    if (bi < 0) return null;
    // 2) Forward node along this edge = the end whose bearing best matches heading.
    int from, to;
    final toJ =
        _angDiff(_bearing(fx, fy, nodes[bj].px, nodes[bj].py), headingDeg);
    final toI =
        _angDiff(_bearing(fx, fy, nodes[bi].px, nodes[bi].py), headingDeg);
    if (toJ <= toI) {
      from = bi;
      to = bj;
    } else {
      from = bj;
      to = bi;
    }
    // 3) Walk stepPx, hopping onto the best-matching edge at each node.
    var px = fx, py = fy, remaining = stepPx, guard = 0;
    while (remaining > 0.5 && guard++ < 16) {
      final tx = nodes[to].px, ty = nodes[to].py;
      final d = sqrt((tx - px) * (tx - px) + (ty - py) * (ty - py));
      if (remaining < d) {
        final f = remaining / d;
        px += (tx - px) * f;
        py += (ty - py) * f;
        remaining = 0;
        break;
      }
      // Reached node `to`: consume the segment, hop to the best forward edge.
      px = tx;
      py = ty;
      remaining -= d;
      var next = -1;
      var bestAng = double.infinity;
      for (final n in adj[to]) {
        if (n == from) continue;
        if (nodes[n].type == 'door') continue; // marker stops short of room doors
        final ang =
            _angDiff(_bearing(tx, ty, nodes[n].px, nodes[n].py), headingDeg);
        if (ang < bestAng) {
          bestAng = ang;
          next = n;
        }
      }
      if (next < 0 || bestAng > 120) break; // dead end / would need a U-turn
      from = to;
      to = next;
    }
    return (x: px, y: py);
  }

  /// Advance [stepPx] FROM node [fromIndex] along the edge to its neighbour
  /// [toIndex] (the CONFIRMED branch), then keep rail-following down that
  /// corridor (hopping by the seed branch's bearing). Unlike [advanceAlongGraph]
  /// — which is ambiguous when started exactly on a vertex (every incident edge
  /// ties at distance 0 and `_bearing(node,node)` is degenerate) — this seeds the
  /// walk with the explicit branch index, so the junction-HOLD release always
  /// replays the banked distance down the RIGHT branch. Null if invalid.
  ({double x, double y})? advanceFromNodeAlongBranch(
      int floor, int fromIndex, int toIndex, double stepPx) {
    final nodes = _nodesByFloor[floor];
    final adj = _adjByFloor[floor];
    if (nodes == null ||
        adj == null ||
        fromIndex < 0 ||
        fromIndex >= nodes.length ||
        toIndex < 0 ||
        toIndex >= nodes.length ||
        stepPx <= 0) {
      return null;
    }
    var px = nodes[fromIndex].px, py = nodes[fromIndex].py;
    var from = fromIndex, to = toIndex;
    // Continue hops along the seed branch's direction.
    final headingDeg = _bearing(
        nodes[fromIndex].px, nodes[fromIndex].py, nodes[toIndex].px, nodes[toIndex].py);
    var remaining = stepPx, guard = 0;
    while (remaining > 0.5 && guard++ < 16) {
      final tx = nodes[to].px, ty = nodes[to].py;
      final d = sqrt((tx - px) * (tx - px) + (ty - py) * (ty - py));
      if (remaining < d) {
        final f = remaining / d;
        px += (tx - px) * f;
        py += (ty - py) * f;
        remaining = 0;
        break;
      }
      px = tx;
      py = ty;
      remaining -= d;
      var next = -1;
      var bestAng = double.infinity;
      for (final n in adj[to]) {
        if (n == from) continue;
        if (nodes[n].type == 'door') continue;
        final ang =
            _angDiff(_bearing(tx, ty, nodes[n].px, nodes[n].py), headingDeg);
        if (ang < bestAng) {
          bestAng = ang;
          next = n;
        }
      }
      if (next < 0 || bestAng > 120) break;
      from = to;
      to = next;
    }
    return (x: px, y: py);
  }

  // Bearing (deg, 0 = image-up, clockwise) of the vector (ax,ay)→(bx,by).
  static double _bearing(double ax, double ay, double bx, double by) =>
      (atan2(bx - ax, -(by - ay)) * 180.0 / pi % 360 + 360) % 360;

  // Smallest absolute angular difference (deg, 0..180).
  static double _angDiff(double a, double b) {
    var d = (a - b).abs() % 360;
    if (d > 180) d = 360 - d;
    return d;
  }

  /// Nearest point on any walkable edge on [floor] to (x,y) — pixels.
  ({double x, double y, double distPx})? nearestPoint(
      double x, double y, int floor) {
    final segs = _segByFloor[floor];
    if (segs == null || segs.isEmpty) return null;
    var bestD = double.infinity, bx = x, by = y;
    for (final s in segs) {
      final dx = s.bx - s.ax, dy = s.by - s.ay;
      final len2 = dx * dx + dy * dy;
      final t = len2 > 0
          ? (((x - s.ax) * dx + (y - s.ay) * dy) / len2).clamp(0.0, 1.0)
          : 0.0;
      final projx = s.ax + t * dx, projy = s.ay + t * dy;
      final d = sqrt((projx - x) * (projx - x) + (projy - y) * (projy - y));
      if (d < bestD) {
        bestD = d;
        bx = projx;
        by = projy;
      }
    }
    return (x: bx, y: by, distPx: bestD);
  }

  /// Nearest point on any NON-door walkable edge (corridor / stair / connector)
  /// on [floor] — used to snap the marker FULLY onto the rail after a Wi-Fi fix
  /// or a (re)seed, so the marker is ALWAYS on a walkable edge (never floating in
  /// a room, in the gray margin, or on a room-door stub). Returns null if the
  /// floor has no graph. Like [nearestPoint] but skips door-stub segments.
  ({double x, double y, double distPx})? nearestRailPoint(
      double x, double y, int floor) {
    final segs = _segByFloor[floor];
    if (segs == null || segs.isEmpty) return null;
    var bestD = double.infinity, bx = x, by = y;
    var found = false;
    for (final s in segs) {
      if (s.isDoor) continue; // never snap onto a room-door stub
      final dx = s.bx - s.ax, dy = s.by - s.ay;
      final len2 = dx * dx + dy * dy;
      final t = len2 > 0
          ? (((x - s.ax) * dx + (y - s.ay) * dy) / len2).clamp(0.0, 1.0)
          : 0.0;
      final projx = s.ax + t * dx, projy = s.ay + t * dy;
      final d = sqrt((projx - x) * (projx - x) + (projy - y) * (projy - y));
      if (d < bestD) {
        bestD = d;
        bx = projx;
        by = projy;
        found = true;
      }
    }
    return found ? (x: bx, y: by, distPx: bestD) : null;
  }

  // ── Vertical-transition predicates ──
  // CRITICAL: prayer rooms / bathrooms are also stored as type 'landmark' in the
  // graph, so a blanket `type=='landmark'` would treat them as floor-transition
  // zones (caused the marker to freeze near, and reseat onto, the men's prayer
  // room). A genuine transition is a stairs/elevator/lift LABEL or a stair_*
  // flight node — never a prayer/bathroom POI.
  static bool _isElevatorLabel(String label) {
    final l = label.toLowerCase();
    return l.contains('elevator') || l.contains('lift');
  }

  static bool _isStairy(String label, String type) =>
      type == 'stair_up' ||
      type == 'stair_down' ||
      type == 'stair_landing' ||
      label.toLowerCase().contains('stair');

  static bool _isTransition(String label, String type) =>
      _isElevatorLabel(label) || _isStairy(label, type);

  /// Nearest stairs/elevator TRANSITION to (x,y) on [floor] — for floor-change
  /// hints/freeze. Returns its label + pixel distance. EXCLUDES prayer/bathroom
  /// POIs (which are also type 'landmark'). Null if none on this floor.
  ({String label, double distPx})? nearestLandmark(
      double x, double y, int floor) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    String? best;
    var bestD = double.infinity;
    for (final n in nodes) {
      if (!_isTransition(n.label, n.type)) continue;
      final d = sqrt((n.px - x) * (n.px - x) + (n.py - y) * (n.py - y));
      if (d < bestD) {
        bestD = d;
        best = n.label;
      }
    }
    return best == null ? null : (label: best, distPx: bestD);
  }

  /// Nearest TRANSITION node POSITION of the requested KIND to (x,y) on [floor]:
  /// [elevator]==true ⇒ only elevator/lift nodes; ==false ⇒ only stairs nodes
  /// (stair_* flights or a stairs landmark). NEVER returns a prayer/bathroom POI
  /// or any room — used to reseat the marker on the MATCHING transition point
  /// after a floor change. Null if that kind isn't on this floor.
  ({double x, double y, double distPx})? nearestTransitionPoint(
      double x, double y, int floor,
      {required bool elevator}) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    var bestD = double.infinity, bx = 0.0, by = 0.0;
    var found = false;
    for (final n in nodes) {
      final match = elevator
          ? _isElevatorLabel(n.label)
          : (!_isElevatorLabel(n.label) && _isStairy(n.label, n.type));
      if (!match) continue;
      final d = sqrt((n.px - x) * (n.px - x) + (n.py - y) * (n.py - y));
      if (d < bestD) {
        bestD = d;
        bx = n.px;
        by = n.py;
        found = true;
      }
    }
    return found ? (x: bx, y: by, distPx: bestD) : null;
  }

  /// Nearest stairs/elevator node POSITION to (x,y) on [floor] — used to seat
  /// the marker at the landmark on the new floor after a floor change, so it
  /// never teleports to a GNN-guessed room mid floor-transition.
  ({double x, double y, double distPx})? nearestLandmarkPoint(
      double x, double y, int floor) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    var bestD = double.infinity, bx = 0.0, by = 0.0;
    var found = false;
    for (final n in nodes) {
      // Transition-only (stairs/elevator), NEVER prayer/bathroom POIs — same
      // convention as nearestLandmark/nearestTransitionPoint.
      if (!_isTransition(n.label, n.type)) continue;
      final d = sqrt((n.px - x) * (n.px - x) + (n.py - y) * (n.py - y));
      if (d < bestD) {
        bestD = d;
        bx = n.px;
        by = n.py;
        found = true;
      }
    }
    return found ? (x: bx, y: by, distPx: bestD) : null;
  }

  /// Nearest stair-flight node TYPE to (x,y) on [floor] within [maxPx], used to
  /// detect whether the user is moving on the UP or DOWN stair branch.
  /// Returns 'stair_up' / 'stair_down' / 'stair_landing', or null. Read-only.
  String? stairTypeAt(double x, double y, int floor, double maxPx) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    String? best;
    var bestD = maxPx * maxPx;
    for (final n in nodes) {
      if (n.type != 'stair_up' &&
          n.type != 'stair_down' &&
          n.type != 'stair_landing') {
        continue;
      }
      final d = (n.px - x) * (n.px - x) + (n.py - y) * (n.py - y);
      if (d < bestD) {
        bestD = d;
        best = n.type;
      }
    }
    return best;
  }

  /// If (x,y) on [floor] is within [maxPx] of a stair LANDING node, returns that
  /// landing's position + its stair name (label prefix, e.g. 'MS'); else null.
  /// Drives the IMMEDIATE cross-floor transition exactly AT the landing.
  ({double x, double y, String stair})? landingHere(
      double x, double y, int floor, double maxPx) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    ({double x, double y, String stair})? best;
    var bestD = maxPx * maxPx;
    for (final n in nodes) {
      if (n.type != 'stair_landing') continue;
      final d = (n.px - x) * (n.px - x) + (n.py - y) * (n.py - y);
      if (d < bestD) {
        bestD = d;
        final i = n.label.indexOf('_');
        best = (
          x: n.px,
          y: n.py,
          stair: i > 0 ? n.label.substring(0, i) : n.label
        );
      }
    }
    return best;
  }

  /// Position of [stair]'s landing node on [floor] (stair = label prefix, e.g.
  /// 'MS'), or null — the seat point after a landing-triggered floor change.
  ({double x, double y})? landingOf(String stair, int floor) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    for (final n in nodes) {
      if (n.type == 'stair_landing' && n.label.startsWith('${stair}_')) {
        return (x: n.px, y: n.py);
      }
    }
    return null;
  }

  /// Seat point on [floor] after a stair floor-transition = a node on the SECOND
  /// stair segment (the flight you EXIT onto on the new floor), so the marker
  /// lands on the matching stairs, not the landing or a random spot.
  ///   goingUp  ⇒ you arrive via the DOWN-flight on the new floor.
  ///   goingDown⇒ you arrive via the UP-flight on the new floor.
  /// Prefers that flight's entrance node (…_0, nearest the corridor exit), else
  /// any node of that flight. Null if the stair has no such flight on [floor].
  ({double x, double y})? stairExitNode(String stair, int floor, bool goingUp) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    final wantType = goingUp ? 'stair_down' : 'stair_up';
    final entryLabel = '${stair}_${goingUp ? "dn" : "up"}_F${floor}_0';
    _Node? entry, anyFlight;
    for (final n in nodes) {
      if (n.type != wantType || !n.label.startsWith('${stair}_')) continue;
      anyFlight ??= n;
      if (n.label == entryLabel) entry = n;
    }
    final pick = entry ?? anyFlight;
    return pick == null ? null : (x: pick.px, y: pick.py);
  }

  /// Nearest stair flight/landing node POSITION to (x,y) on [floor] — used to
  /// seat the marker on the MATCHING stair segment after a GNN-driven floor
  /// change (so it lands on the stairs, not a room or a random spot). The caller
  /// should only use it when distPx is small (else the user took the elevator).
  /// Null if the floor has no stair nodes.
  ({double x, double y, double distPx})? nearestStairNodePoint(
      double x, double y, int floor) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    var bestD = double.infinity, bx = 0.0, by = 0.0;
    var found = false;
    for (final n in nodes) {
      if (n.type != 'stair_up' &&
          n.type != 'stair_down' &&
          n.type != 'stair_landing') {
        continue;
      }
      final d = (n.px - x) * (n.px - x) + (n.py - y) * (n.py - y);
      if (d < bestD) {
        bestD = d;
        bx = n.px;
        by = n.py;
        found = true;
      }
    }
    return found ? (x: bx, y: by, distPx: sqrt(bestD)) : null;
  }

  /// Label of the nearest ROOM door node to (x,y) on [floor] (for graph-aware
  /// rerouting from the user's current position). Null if none.
  String? nearestRoomLabel(double x, double y, int floor) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return null;
    String? best;
    var bestD = double.infinity;
    for (final n in nodes) {
      if (n.type != 'door') continue;
      final d = sqrt((n.px - x) * (n.px - x) + (n.py - y) * (n.py - y));
      if (d < bestD) {
        bestD = d;
        best = n.label;
      }
    }
    return best;
  }

  /// Orientation of the nearest NON-door edge to (x,y) on [floor] — used to pick
  /// the correct per-axis pixels-per-metre for a PDR step (horizontal edge → x
  /// scale, vertical → y scale). Returns [CorridorAxis.none] for a diagonal edge
  /// or when the floor has no edges (caller then uses the scalar average).
  CorridorAxis edgeAxisAt(double x, double y, int floor) {
    final segs = _segByFloor[floor];
    if (segs == null || segs.isEmpty) return CorridorAxis.none;
    var bestD = double.infinity;
    var axis = CorridorAxis.none;
    for (final s in segs) {
      if (s.isDoor) continue;
      final dx = s.bx - s.ax, dy = s.by - s.ay;
      final len2 = dx * dx + dy * dy;
      final t = len2 > 0
          ? (((x - s.ax) * dx + (y - s.ay) * dy) / len2).clamp(0.0, 1.0)
          : 0.0;
      final px = s.ax + t * dx, py = s.ay + t * dy;
      final d = (px - x) * (px - x) + (py - y) * (py - y);
      if (d < bestD) {
        bestD = d;
        axis = s.axis;
      }
    }
    return axis;
  }

  // ── Junction-HOLD support ────────────────────────────────────────────────
  // The marker is pinned at an INTERSECTION until the user's branch is confirmed
  // from heading; the banked PDR distance is then replayed along the chosen
  // branch via [advanceAlongGraph]. An intersection = a node offering a real
  // CHOICE of direction: ≥ 3 non-door neighbours in ≥ 3 DISTINCT directions.
  // (Plain degree is NOT enough — a corridor node + a door stub, or two collinear
  // corridor segments, is degree-2/3 but only 1-2 real directions. Counting
  // DISTINCT bearings excludes those, so only true forks/T/+ crossings qualify —
  // matching the real marked intersections, not normal corridor/door nodes.)

  /// Number of non-door neighbours of node [nodeIndex] on [floor]. 0 if invalid.
  int _nonDoorDegree(int floor, int nodeIndex) {
    final nodes = _nodesByFloor[floor];
    final adj = _adjByFloor[floor];
    if (nodes == null || adj == null || nodeIndex < 0 || nodeIndex >= adj.length) {
      return 0;
    }
    var deg = 0;
    for (final n in adj[nodeIndex]) {
      if (n >= 0 && n < nodes.length && nodes[n].type != 'door') deg++;
    }
    return deg;
  }

  /// Number of DISTINCT outward directions (non-door branches clustered by
  /// bearing, ≥ [sepDeg] apart) from node [nodeIndex] on [floor]. This is the
  /// real "choice of branches" count: collinear/opposite corridor segments and
  /// near-parallel kinks collapse into one direction each, so a plain corridor
  /// node = 2 directions (forward/back) and only a genuine fork/T/+ reaches 3+.
  int _distinctNonDoorDirections(int floor, int nodeIndex, {double sepDeg = 35}) {
    final nodes = _nodesByFloor[floor];
    final adj = _adjByFloor[floor];
    if (nodes == null || adj == null || nodeIndex < 0 || nodeIndex >= adj.length) {
      return 0;
    }
    final bearings = <double>[];
    for (final n in adj[nodeIndex]) {
      if (n < 0 || n >= nodes.length || nodes[n].type == 'door') continue;
      bearings.add(_bearing(
          nodes[nodeIndex].px, nodes[nodeIndex].py, nodes[n].px, nodes[n].py));
    }
    final used = List<bool>.filled(bearings.length, false);
    var distinct = 0;
    for (var i = 0; i < bearings.length; i++) {
      if (used[i]) continue;
      distinct++;
      for (var j = i + 1; j < bearings.length; j++) {
        if (!used[j] && _angDiff(bearings[i], bearings[j]) <= sepDeg) used[j] = true;
      }
    }
    return distinct;
  }

  /// Nearest INTERSECTION node (≥ 3 DISTINCT non-door directions, or an explicit
  /// `junction`) to (x,y) on [floor] within [maxPx]. Returns its exact pixel pos,
  /// node [index] (stable key for [branchesAt]), non-door [degree] and [distPx].
  /// Null if the floor has no graph or none qualifies within [maxPx]. A normal
  /// corridor node or a corridor+door-stub node is NOT a junction (only 1-2
  /// distinct directions) so the hold never fires on plain corridor walking.
  ({double x, double y, int index, int degree, double distPx})?
      nearestJunctionNode(double x, double y, int floor, double maxPx) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null || nodes.isEmpty) return null;
    final maxD2 = maxPx * maxPx;
    var bestD = double.infinity;
    var bi = -1;
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].type == 'door') continue;
      final dx = nodes[i].px - x, dy = nodes[i].py - y;
      final d = dx * dx + dy * dy;
      if (d >= bestD || d > maxD2) continue; // cheap reject BEFORE direction scan
      // Real choice of branches = ≥3 DISTINCT directions (not collinear/door).
      if (_distinctNonDoorDirections(floor, i) < 3 && nodes[i].type != 'junction') {
        continue;
      }
      bestD = d;
      bi = i;
    }
    if (bi < 0) return null;
    final distPx = sqrt(bestD);
    return (
      x: nodes[bi].px,
      y: nodes[bi].py,
      index: bi,
      degree: _nonDoorDegree(floor, bi),
      distPx: distPx,
    );
  }

  /// Test-only: how many nodes on [floor] qualify as real junctions (≥3 distinct
  /// non-door directions, or explicit `junction`). Verifies the hold fires only
  /// at real intersections — not every corridor/door-stub node.
  @visibleForTesting
  int junctionCount(int floor) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null) return 0;
    var c = 0;
    for (var i = 0; i < nodes.length; i++) {
      if (nodes[i].type == 'door') continue;
      if (_distinctNonDoorDirections(floor, i) >= 3 ||
          nodes[i].type == 'junction') {
        c++;
      }
    }
    return c;
  }

  /// Outward branches from node [nodeIndex] on [floor]: one entry per NON-door
  /// neighbour as {neighbour index, bearing FROM the node TO it} (deg, 0 = up,
  /// CW). If [backBearingDeg] is given, drops any branch within [backExcludeDeg]
  /// of it (the back-branch the user arrived from — never confirm a U-turn).
  List<({int toIndex, double bearingDeg})> branchesAt(int floor, int nodeIndex,
      {double? backBearingDeg, double backExcludeDeg = 60}) {
    final nodes = _nodesByFloor[floor];
    final adj = _adjByFloor[floor];
    if (nodes == null ||
        adj == null ||
        nodeIndex < 0 ||
        nodeIndex >= adj.length) {
      return const [];
    }
    final out = <({int toIndex, double bearingDeg})>[];
    for (final n in adj[nodeIndex]) {
      if (n < 0 || n >= nodes.length) continue;
      if (nodes[n].type == 'door') continue;
      final b = _bearing(
          nodes[nodeIndex].px, nodes[nodeIndex].py, nodes[n].px, nodes[n].py);
      if (backBearingDeg != null &&
          _angDiff(b, backBearingDeg) <= backExcludeDeg) {
        continue; // exclude the back-branch
      }
      out.add((toIndex: n, bearingDeg: b));
    }
    return out;
  }

  /// Bearing (deg, 0 = up, CW) from node [fromIndex] to node [toIndex] on
  /// [floor]. 0 if either index is invalid. Lets callers derive the back-branch
  /// bearing without duplicating the bearing math.
  double bearingToNode(int floor, int fromIndex, int toIndex) {
    final nodes = _nodesByFloor[floor];
    if (nodes == null ||
        fromIndex < 0 ||
        fromIndex >= nodes.length ||
        toIndex < 0 ||
        toIndex >= nodes.length) {
      return 0;
    }
    return _bearing(nodes[fromIndex].px, nodes[fromIndex].py, nodes[toIndex].px,
        nodes[toIndex].py);
  }

  // ── Corridor context (Round-1 diagnostics; Round-2 movement assist) ───────
  // Bands are expressed in METRES and converted to pixels via the caller's
  // pxPerMeter, so they are correct on every floor's image scale.
  static const double _corridorBandM = 1.5;
  static const double _junctionRadiusM = 2.5;
  static const double _landmarkRadiusM = 2.5;

  /// Classifies (x,y) on [floor] against the TYPED walkable graph:
  ///  • [axis] — the corridor orientation to follow when the point is
  ///    confidently inside ONE straight corridor; `none` in open areas, at
  ///    junctions, or where the horizontal and vertical corridors are equally
  ///    close (ambiguous → keep movement free).
  ///  • [distPx] — distance to that corridor's centreline (min of H/V).
  ///  • [nearJunction] / [nearLandmark] — within range of an explicit junction
  ///    / stairs-elevator node (movement should stay free there).
  ///
  /// Read-only — moves nothing. [pxPerMeter] sizes the bands for this floor.
  ({CorridorAxis axis, double distPx, bool nearJunction, bool nearLandmark})
      corridorContext(double x, double y, int floor, double pxPerMeter) {
    final bandPx = _corridorBandM * pxPerMeter;
    final jR2 = pow(_junctionRadiusM * pxPerMeter, 2).toDouble();
    final lR2 = pow(_landmarkRadiusM * pxPerMeter, 2).toDouble();

    // Nearest horizontal- and vertical-corridor edges (door/landmark stubs and
    // diagonal segments excluded — only real, axis-aligned corridors count).
    var dH = double.infinity, dV = double.infinity;
    final segs = _segByFloor[floor];
    if (segs != null) {
      for (final s in segs) {
        if (!s.isCorridor || s.axis == CorridorAxis.none) continue;
        final d = _distToSeg(x, y, s);
        if (s.axis == CorridorAxis.horizontal) {
          if (d < dH) dH = d;
        } else if (d < dV) {
          dV = d;
        }
      }
    }

    var nearJunction = false, nearLandmark = false;
    final nodes = _nodesByFloor[floor];
    if (nodes != null) {
      for (final n in nodes) {
        final dd = (n.px - x) * (n.px - x) + (n.py - y) * (n.py - y);
        if (!nearJunction && n.type == 'junction' && dd < jR2) {
          nearJunction = true;
        }
        // Transition-only (stairs/elevator) — prayer/bathroom POIs are also
        // type 'landmark' but must NOT register as a floor-transition zone.
        if (!nearLandmark && dd < lR2 && _isTransition(n.label, n.type)) {
          nearLandmark = true;
        }
      }
    }

    final inH = dH <= bandPx, inV = dV <= bandPx;
    CorridorAxis axis;
    if (nearJunction || (inH && inV)) {
      axis = CorridorAxis.none; // junction / both-axes ambiguous → keep free
    } else if (inH && dH <= dV) {
      axis = CorridorAxis.horizontal;
    } else if (inV) {
      axis = CorridorAxis.vertical;
    } else {
      axis = CorridorAxis.none; // open area (neither corridor in range)
    }
    return (
      axis: axis,
      distPx: min(dH, dV),
      nearJunction: nearJunction,
      nearLandmark: nearLandmark,
    );
  }

  /// Bearing (deg, 0 = image-up, clockwise) of the nearest CORRIDOR segment to
  /// (x,y) on [floor], oriented to match [refHeadingDeg] (the user's current
  /// facing): of the segment's two opposite directions, the one closest to
  /// refHeadingDeg. Null if no corridor segment within [maxDistPx]. Used for the
  /// one-tap "align to corridor" heading calibration.
  double? nearestCorridorBearing(
      double x, double y, int floor, double refHeadingDeg,
      {double maxDistPx = double.infinity}) {
    final segs = _segByFloor[floor];
    if (segs == null || segs.isEmpty) return null;
    var bestD = double.infinity;
    _Seg? best;
    for (final s in segs) {
      if (!s.isCorridor || s.axis == CorridorAxis.none) continue;
      final d = _distToSeg(x, y, s);
      if (d < bestD) {
        bestD = d;
        best = s;
      }
    }
    if (best == null || bestD > maxDistPx) return null;
    final dx = best.bx - best.ax, dy = best.by - best.ay;
    // Image frame (y down): bearing of (dx,dy) with 0=up, CW+ is atan2(dx,−dy).
    final b = (atan2(dx, -dy) * 180.0 / pi + 360) % 360;
    final alt = (b + 180) % 360;
    double diff(double a, double c) {
      var dd = (a - c).abs() % 360;
      if (dd > 180) dd = 360 - dd;
      return dd;
    }
    // Pick the orientation closest to where the user is facing.
    return diff(b, refHeadingDeg) <= diff(alt, refHeadingDeg) ? b : alt;
  }

  // Perpendicular distance from (x,y) to segment [s] (pixels).
  static double _distToSeg(double x, double y, _Seg s) {
    final dx = s.bx - s.ax, dy = s.by - s.ay;
    final len2 = dx * dx + dy * dy;
    final t = len2 > 0
        ? (((x - s.ax) * dx + (y - s.ay) * dy) / len2).clamp(0.0, 1.0)
        : 0.0;
    final px = s.ax + t * dx, py = s.ay + t * dy;
    return sqrt((px - x) * (px - x) + (py - y) * (py - y));
  }

  static bool _isCorridorType(String t) =>
      t == 'h_corridor' || t == 'v_corridor' || t == 'junction';

  // Segment orientation from geometry (corridors are axis-aligned; a clearly
  // diagonal stub returns `none` so it is never followed as a corridor).
  static CorridorAxis _segAxis(double ax, double ay, double bx, double by) {
    final dx = (bx - ax).abs(), dy = (by - ay).abs();
    if (dx >= 2 * dy) return CorridorAxis.horizontal;
    if (dy >= 2 * dx) return CorridorAxis.vertical;
    return CorridorAxis.none;
  }
}
