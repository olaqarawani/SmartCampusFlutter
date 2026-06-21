// lib/config/map_calibration.dart
//
// Room-door anchors + real-world(metre) → image-pixel transform.
//
// ─────────────────────────────────────────────────────────────────────────
// WHY NOT `pixel_x = 420 + x*5` ?
// The measured door pixels already live in RoomPixels (floor_config.dart) and
// are the ground truth: on floor 2, Room304=(235,280) and Room306=(235,221) →
// 59 px apart, which matches the measured ~58 px. Those pixels are NOT produced
// by `420 + x*5`; that formula gives (450,374)/(450,414) — wrong location, wrong
// spacing (40 px), wrong origin. The true map relationship is ≈7 px/m with the
// Y axis INVERTED (increasing map-y goes UP the image) and a per-floor origin.
//
// Therefore room-door anchors come from RoomPixels (exact). The metre→pixel
// transform below is only a FALLBACK, used to place the GNN's continuous (x,y)
// metre output when a zone has no measured pixel. Constants are fitted from
// RoomPixels (floor 2 is verified; others are close approximations — re-measure
// if you need them exact).
// ─────────────────────────────────────────────────────────────────────────

import 'floor_config.dart';

class MapCalibration {
  MapCalibration._();

  // Representative NEW-image scale (≈3× the old ~7.4 px/m). Per-floor pxPerMeter
  // below is authoritative; this is only the default before a floor is set.
  static const double pixelsPerMeter = 22.0;

  // Per-floor affine: METRES → OLD-image pixels (px = ox + sx*x). The server's
  // GNN metres + graph were authored in the OLD ~340-px space, so this stays in
  // old space and is bridged to the new image by [oldPixelToNew].
  static const Map<int, ({double ox, double oy, double sx, double sy})> _affine = {
    0: (ox: 330.0, oy: 433.0, sx: -11.5, sy: -8.2),
    1: (ox: 335.0, oy: 488.0, sx: -11.5, sy: -8.2),
    2: (ox: 275.0, oy: 420.0, sx: -6.7, sy: -7.375), // verified from RoomPixels
    3: (ox: 300.0, oy: 425.0, sx: -6.7, sy: -7.2),
    4: (ox: 300.0, oy: 418.0, sx: -6.7, sy: -7.2),
  };

  // ── OLD-image-pixel → NEW 1041×2160 image-pixel bridge ──
  // Per-floor independent x/y affine, least-squares fitted (with outlier
  // rejection) from the matching door anchors in the OLD code vs the NEW
  // Pixel_Coordinates files. INTERIM: maps the server's old-space graph, route
  // and GNN-fallback pixels onto the new images until the server graph is
  // regenerated in 1041×2160. Exact room anchors come from RoomPixels untouched.
  static const Map<int, ({double ax, double bx, double ay, double by})> _oldToNew = {
    0: (ax: 2.8075, bx: 28.0, ay: 2.9159, by: 131.1),
    1: (ax: 2.9702, bx: 2.3, ay: 3.1000, by: -53.4),
    2: (ax: 3.0296, bx: 11.1, ay: 3.6704, by: -88.9),
    3: (ax: 2.8591, bx: -6.7, ay: 3.0386, by: 22.5),
    4: (ax: 2.9890, bx: -11.2, ay: 3.1133, by: -4.8),
  };

  /// Maps an OLD-space (server / bundled-graph / route) pixel onto the NEW
  /// 1041×2160 image space. Falls back to floor 2's transform if unknown.
  static (double, double) oldPixelToNew(double x, double y, int floor) {
    final t = _oldToNew[floor] ?? _oldToNew[2]!;
    return (t.ax * x + t.bx, t.ay * y + t.by);
  }

  /// Real/map metres → NEW floor-plan image pixels (FALLBACK for GNN continuous
  /// output / corridor zones that have no measured door anchor).
  static (double, double) meterToPixel(double xMeters, double yMeters, int floor) {
    final c = _affine[floor] ?? _affine[2]!;
    return oldPixelToNew(c.ox + xMeters * c.sx, c.oy + yMeters * c.sy, floor);
  }

  /// Per-axis image scale (pixels per metre) for [floor] on the NEW image: the
  /// old metre→pixel scale times the old→new image scale, so PDR steps move the
  /// marker the SAME amount the new map places rooms. X and Y returned separately
  /// (the map is anisotropic):
  ///   Δpx = +stepMeters * sxAbs * sin(mapHeading)
  ///   Δpy = -stepMeters * syAbs * cos(mapHeading)   (image-up is −y)
  static (double sxAbs, double syAbs) pxPerMeter(int floor) {
    final c = _affine[floor] ?? _affine[2]!;
    final t = _oldToNew[floor] ?? _oldToNew[2]!;
    return (c.sx.abs() * t.ax, c.sy.abs() * t.ay);
  }
}

/// Resolves a GNN zone name (e.g. "Room304", "Lab303", "Office314") to its
/// image-pixel door anchor. Primary source = measured RoomPixels; this is the
/// "entry-point door anchor" used to keep nearby rooms separate.
class RoomAnchors {
  RoomAnchors._();

  static const Map<String, String> _landmarkAliases = {
    'mainstairs': 'MainStairs',
    'main_stairs': 'MainStairs',
    'secondarystairs': 'SecondaryStairs',
    'emergencystairs': 'EmergencyStairs',
    'emergency-stairs': 'EmergencyStairs',
    'elevator': 'Elevator',
    'bathroom': 'Bathroom',
    'womenprayer': 'WomenPrayer',
    'menprayer': 'MenPrayer',
  };

  /// Like [resolve], but when a room has several measured doors (e.g. '109' and
  /// '109_d2', or '417.1'/'417.2') it returns the door NEAREST to (fromX,fromY)
  /// — so the marker enters through the closest valid door, not through a wall.
  static (double, double)? resolveNearest(
      String? zone, int floor, double fromX, double fromY) {
    if (zone == null || zone.isEmpty) return null;
    final m = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(zone);
    if (m == null) return resolve(zone, floor); // landmark → single anchor
    final base = m.group(1)!;
    final all = RoomPixels.allFor(floor);
    if (all == null) return resolve(zone, floor);

    (double, double)? best;
    var bestD = double.infinity;
    all.forEach((key, px) {
      final belongs =
          key == base || key.startsWith('$base.') || key.startsWith('${base}_');
      if (!belongs) return;
      final d = (px.$1 - fromX) * (px.$1 - fromX) +
          (px.$2 - fromY) * (px.$2 - fromY);
      if (d < bestD) {
        bestD = d;
        best = px;
      }
    });
    return best ?? resolve(zone, floor);
  }

  /// Returns the door-anchor pixel for [zone] on [floor], or null if unknown.
  static (double, double)? resolve(String? zone, int floor) {
    if (zone == null || zone.isEmpty) return null;

    // 1) Room/Lab/Office number → RoomPixels key (e.g. "Room417.1" → "417.1").
    final m = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(zone);
    if (m != null) {
      final hit = RoomPixels.get(floor, m.group(1)!);
      if (hit != null) return hit;
    }

    // 2) Landmark zones (stairs / elevator / bathroom / prayer rooms).
    final key = zone.toLowerCase().replaceAll(' ', '');
    for (final entry in _landmarkAliases.entries) {
      if (key.contains(entry.key.replaceAll(RegExp(r'[_-]'), ''))) {
        final hit = RoomPixels.get(floor, entry.value);
        if (hit != null) return hit;
      }
    }
    return null;
  }
}
