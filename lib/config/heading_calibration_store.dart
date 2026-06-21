// lib/config/heading_calibration_store.dart
//
// Persists the MAP-NORTH calibration — how the magnetic compass maps to the
// floor-plan's "up". Two values:
//   • offset  — degrees, the calibration constant
//   • sign    — +1 normal, −1 if the device's compass runs BACKWARDS (turning
//               clockwise decreases the magnetic heading; common on some phones)
//
//     mapHeadingDeg = normalize(sign * magneticHeading − offset)
//
// Both are calibrated once in Test 10 (the four-direction lock auto-derives the
// sign from a perpendicular pair) and reused on every launch.

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class HeadingCalibration {
  final double offsetDeg;
  final double sign; // +1 or -1
  const HeadingCalibration(this.offsetDeg, this.sign);
}

class HeadingCalibrationStore {
  HeadingCalibrationStore._();

  static const String _offsetKey = 'map_north_offset_deg';
  static const String _signKey = 'map_heading_sign';
  // Test 13: per-direction calibration table — pairs of
  // (target map angle, averaged measured magnetic heading).
  static const String _tableKey = 'heading_cal_table';
  // Test 14: per-direction validation rows (raw/cal/expected/error/verdict).
  static const String _validationKey = 'heading_validation_results';
  // Simple additive fine-tune offset (deg), set by "align to corridor".
  static const String _fineOffsetKey = 'heading_fine_offset_deg';

  /// Returns the saved calibration, or null if never calibrated.
  static Future<HeadingCalibration?> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(_offsetKey)) return null;
      final off = prefs.getDouble(_offsetKey) ?? 0;
      final sign = prefs.getDouble(_signKey) ?? 1.0;
      return HeadingCalibration(off, sign >= 0 ? 1.0 : -1.0);
    } catch (e) {
      debugPrint('[HeadingCal] load failed: $e');
      return null;
    }
  }

  /// Saves [offsetDeg] (normalised to 0..360) and [sign] (+1/−1).
  static Future<void> save(double offsetDeg, double sign) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_offsetKey, (offsetDeg % 360 + 360) % 360);
      await prefs.setDouble(_signKey, sign >= 0 ? 1.0 : -1.0);
    } catch (e) {
      debugPrint('[HeadingCal] save failed: $e');
    }
  }

  /// Saves the Test-13 per-direction table (target → measured magnetic).
  static Future<void> saveTable(
      List<({double target, double measured})> table) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list =
          table.map((e) => {'t': e.target, 'm': e.measured}).toList();
      await prefs.setString(_tableKey, jsonEncode(list));
    } catch (e) {
      debugPrint('[HeadingCal] saveTable failed: $e');
    }
  }

  /// Loads the Test-13 table, or null if none.
  static Future<List<({double target, double measured})>?> loadTable() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final s = prefs.getString(_tableKey);
      if (s == null) return null;
      final list = (jsonDecode(s) as List).map((e) {
        final m = e as Map<String, dynamic>;
        return (
          target: (m['t'] as num).toDouble(),
          measured: (m['m'] as num).toDouble()
        );
      }).toList();
      return list.length >= 2 ? list : null;
    } catch (e) {
      debugPrint('[HeadingCal] loadTable failed: $e');
      return null;
    }
  }

  /// Saves the Test-14 validation rows (list of JSON maps).
  static Future<void> saveValidation(List<Map<String, dynamic>> rows) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_validationKey, jsonEncode(rows));
    } catch (e) {
      debugPrint('[HeadingCal] saveValidation failed: $e');
    }
  }

  /// Loads the Test-14 validation rows, or null if none.
  static Future<List<Map<String, dynamic>>?> loadValidation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final s = prefs.getString(_validationKey);
      if (s == null) return null;
      return (jsonDecode(s) as List)
          .map((e) => (e as Map).cast<String, dynamic>())
          .toList();
    } catch (e) {
      debugPrint('[HeadingCal] loadValidation failed: $e');
      return null;
    }
  }

  /// Clears only the Test-14 validation rows.
  static Future<void> clearValidation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_validationKey);
    } catch (_) {}
  }

  /// Saves the fine-tune heading offset (deg, normalised 0..360).
  static Future<void> saveHeadingOffset(double deg) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_fineOffsetKey, (deg % 360 + 360) % 360);
    } catch (e) {
      debugPrint('[HeadingCal] saveHeadingOffset failed: $e');
    }
  }

  /// Loads the fine-tune heading offset (deg); 0 if never set.
  static Future<double> loadHeadingOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getDouble(_fineOffsetKey) ?? 0.0;
    } catch (e) {
      debugPrint('[HeadingCal] loadHeadingOffset failed: $e');
      return 0.0;
    }
  }

  /// Clears ALL heading calibration (offset/sign + Test-13 table + Test-14 +
  /// the fine-tune offset).
  static Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_offsetKey);
      await prefs.remove(_signKey);
      await prefs.remove(_tableKey);
      await prefs.remove(_validationKey);
      await prefs.remove(_fineOffsetKey);
    } catch (e) {
      debugPrint('[HeadingCal] clear failed: $e');
    }
  }
}
