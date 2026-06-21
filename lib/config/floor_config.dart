// Configuration for each floor's map
//
// ⭐ Simple pixel-based system:
// Each room has a known pixel position in its floor plan image.
// To show a marker on Room109, we lookup its pixel directly — no math.

class FloorConfig {
  final int floor;
  final String name;
  final String imagePath;
  final double imageWidth;
  final double imageHeight;

  const FloorConfig({
    required this.floor,
    required this.name,
    required this.imagePath,
    required this.imageWidth,
    required this.imageHeight,
  });
}

class FloorConfigs {
  FloorConfigs._();

  // All floor images re-exported at a uniform 1041×2160 (new resolution).
  static const List<FloorConfig> all = [
    FloorConfig(
      floor: 0,
      name: 'Ground Floor',
      imagePath: 'assets/maps/floor_0.png',
      imageWidth: 1041,
      imageHeight: 2160,
    ),
    FloorConfig(
      floor: 1,
      name: 'First Floor',
      imagePath: 'assets/maps/floor_1.png',
      imageWidth: 1041,
      imageHeight: 2160,
    ),
    FloorConfig(
      floor: 2,
      name: 'Second Floor',
      imagePath: 'assets/maps/floor_2.png',
      imageWidth: 1041,
      imageHeight: 2160,
    ),
    FloorConfig(
      floor: 3,
      name: 'Third Floor',
      imagePath: 'assets/maps/floor_3.png',
      imageWidth: 1041,
      imageHeight: 2160,
    ),
    FloorConfig(
      floor: 4,
      name: 'Fourth Floor',
      imagePath: 'assets/maps/floor_44.png',
      imageWidth: 1041,
      imageHeight: 2160,
    ),
  ];

  static FloorConfig forFloor(int floor) {
    return all.firstWhere(
      (f) => f.floor == floor,
      orElse: () => all.first,
    );
  }
}

// ═══════════════════════════════════════════════════════════
// ⭐ Room pixel lookup table
// Maps room number → (pixel_x, pixel_y) in its floor plan image
// These are the EXACT pixel positions the user measured.
// ═══════════════════════════════════════════════════════════
class RoomPixels {
  RoomPixels._();

  // Floor 0 — image 1041×2160 (new). Source: Pixel_Coordinates docx.
  static const Map<String, (double, double)> floor0 = {
    '109': (674, 660),     // الباب الأول
    '109_d2': (680, 960),  // الباب الثاني (file lists '109' twice → 2 doors)
    '110': (721, 751),
    '108': (714, 936),
    '106': (719, 989),     // file lists '106' twice (≈same point); duplicate ignored
    '107': (659, 1110),
    '115': (449, 1314),
    '117': (375, 1315),
    '119': (300, 1315),
    '121': (227, 1321),
    '114': (369, 1274),
    '116': (301, 1276),
    '113': (234, 1270),    // ⚠ file says '113' where the OLD map had '103'
    '118': (163, 1270),
    // Landmarks
    'SecondaryStairs': (716, 582),
    'Bathroom': (666, 614),
    'MainStairs': (781, 1203),
    'Elevator': (861, 1300),
    'EmergencyStairs': (97, 1281),
  };

  // Floor 1 — image 1041×2160 (new). Source: Pixel_Coordinates docx.
  static const Map<String, (double, double)> floor1 = {
    '207': (701, 779),
    '206': (761, 754),
    '204': (761, 956),
    '205': (701, 993),
    '202': (761, 1032),
    '203': (701, 1171),
    '214': (433, 1341),
    '216': (361, 1341),
    '218': (289, 1341),
    '220': (219, 1341),
    '222': (143, 1341),
    '215': (449, 1399),
    '217': (375, 1399),
    '219': (301, 1399),
    '221': (229, 1399),
    // Landmarks (⚠ no Bathroom/WC provided for this floor)
    'SecondaryStairs': (761, 564),
    'MainStairs': (829, 1255),
    'Elevator': (901, 1369),
    'EmergencyStairs': (105, 1341),
  };

  // Floor 2 — image 1041×2160 (new). Source: Pixel_Coordinates docx.
  static const Map<String, (double, double)> floor2 = {
    '307': (659, 750),
    '306': (716, 730),
    '305': (659, 940),
    '304': (716, 933),
    '302': (716, 1045),
    '303': (659, 1152),
    '314': (443, 1337),
    '316': (377, 1337),
    '318': (309, 1337),
    '320': (244, 1337),
    '322': (178, 1337),
    '321': (238, 1385),
    '319': (307, 1385),
    '317': (375, 1385),
    '315': (441, 1385),
    // Landmarks (⚠ no Bathroom/WC provided for this floor)
    'SecondaryStairs': (716, 547),
    'MainStairs': (780, 1248),
    'Elevator': (855, 1359),
    'EmergencyStairs': (121, 1337),
  };

  // Floor 3 — image 1041×2160 (new). Source: Pixel_Coordinates docx.
  static const Map<String, (double, double)> floor3 = {
    '406': (742, 649),
    '407': (690, 679),
    '405': (694, 865),
    '404': (741, 841),
    '402': (742, 904),
    '403': (687, 1038),
    '414': (435, 1184),
    '416': (298, 1184),
    '418': (167, 1183),
    '415': (457, 1237),
    '417.1': (388, 1243),
    '417.2': (319, 1245),
    // Landmarks (⚠ no Bathroom/WC provided for this floor)
    'SecondaryStairs': (737, 464),
    'MainStairs': (800, 1115),
    'Elevator': (872, 1220),
    'EmergencyStairs': (111, 1192),
  };

  // Floor 4 — image 1041×2160 (new, file named floor_44.png). Source: Pixel_Coordinates docx.
  static const Map<String, (double, double)> floor4 = {
    '506': (745, 539),
    '507': (696, 579),
    '505': (699, 755),
    '504': (743, 727),
    '502': (741, 729),     // ⚠ ≈ same point as 504 in the file (possible mis-measure)
    '503': (689, 912),
    '514': (456, 1074),
    '516': (415, 1076),
    '515': (468, 1110),
    '517': (400, 1116),
    '519': (334, 1117),    // new room (not present in the old map)
    '518': (321, 1074),
    '520': (268, 1074),
    '521': (265, 1113),
    '522': (185, 1074),
    // Landmarks (⚠ no Bathroom/WC and no SecondaryStairs on floor 4)
    'WomenPrayer': (742, 373),  // from Pixel_Coordinates (1).docx
    'MainStairs': (800, 996),
    'Elevator': (874, 1215),
    'MenPrayer': (881, 1197),   // file A labels this point "Sec"; file B's Y=119 is a typo
    'EmergencyStairs': (135, 1076),
  };

  /// Get pixel position for a room on a specific floor.
  /// Returns null if room not in the lookup table.
  static (double, double)? get(int floor, String roomNumber) {
    final clean = roomNumber.trim();
    switch (floor) {
      case 0:
        return floor0[clean];
      case 1:
        return floor1[clean];
      case 2:
        return floor2[clean];
      case 3:
        return floor3[clean];
      case 4:
        return floor4[clean];
      default:
        return null;
    }
  }

  /// All measured pixels for a floor (room/door keys → pixel). Used to find the
  /// nearest of multiple doors for the same room (e.g. '109' vs '109_d2').
  static Map<String, (double, double)>? allFor(int floor) {
    switch (floor) {
      case 0:
        return floor0;
      case 1:
        return floor1;
      case 2:
        return floor2;
      case 3:
        return floor3;
      case 4:
        return floor4;
      default:
        return null;
    }
  }
}