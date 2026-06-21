// services/wifi_localization_service.dart
//
// Wi-Fi scanning + BSSID localization service
// منفصل عن api_service.dart عشان ما يكسر الكود الموجود
//
// Usage:
//   final svc = WifiLocalizationService();
//   await svc.requestPermissions();
//   final result = await svc.scanAndLocalize();
//   print('You are at: ${result.location}');

import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:wifi_scan/wifi_scan.dart';
import 'package:permission_handler/permission_handler.dart';
import '../config/app_constants.dart';

// ─── Result Model ───
class LocalizationResult {
  final bool success;
  final String location; // Room108, Lab305, etc. (V4 zone name)
  final double x;
  final double y;
  final int floor;
  final double confidence;
  final String? rawZone; // قبل SmartDecider
  final bool smoothed; // هل SmartDecider صحح النتيجة؟
  final double stability; // 0-1
  final List<String> group; // مجموعة الـ confusion (لو موجودة)
  final int matchedWaps;
  final int totalBssids;
  // Pixel coordinates of the nearest corridor node — for accurate marker placement
  final double? sourcePx;
  final double? sourcePy;
  // GNN top-5 candidate zones with probabilities — used by PDR/GNN fusion to
  // disambiguate confusable nearby rooms (e.g. 304 vs 306).
  final List<({String zone, double prob})> top5;

  LocalizationResult({
    required this.success,
    required this.location,
    required this.x,
    required this.y,
    required this.floor,
    required this.confidence,
    this.rawZone,
    this.smoothed = false,
    this.stability = 1.0,
    this.group = const [],
    this.matchedWaps = 0,
    this.totalBssids = 0,
    this.sourcePx,
    this.sourcePy,
    this.top5 = const [],
  });

  factory LocalizationResult.fromJson(Map<String, dynamic> j) {
    return LocalizationResult(
      success: j['success'] as bool? ?? false,
      location: j['location'] as String? ?? '',
      x: ((j['x'] as num?) ?? 0).toDouble(),
      y: ((j['y'] as num?) ?? 0).toDouble(),
      floor: (j['floor'] as num?)?.toInt() ?? 0,
      confidence: ((j['gnn_confidence'] as num?) ?? 0).toDouble(),
      rawZone: j['raw_zone'] as String?,
      smoothed: j['smoothed'] as bool? ?? false,
      stability: ((j['stability'] as num?) ?? 1.0).toDouble(),
      group: (j['group'] as List? ?? []).map((e) => e.toString()).toList(),
      matchedWaps: (j['matched_waps'] as num?)?.toInt() ?? 0,
      totalBssids: (j['total_bssids'] as num?)?.toInt() ?? 0,
      sourcePx: (j['source_px'] as num?)?.toDouble(),
      sourcePy: (j['source_py'] as num?)?.toDouble(),
      top5: ((j['top5'] as List?) ?? [])
          .whereType<Map>()
          .map((e) => (
                zone: (e['zone'] ?? '').toString(),
                prob: ((e['prob'] as num?) ?? 0).toDouble(),
              ))
          .where((e) => e.zone.isNotEmpty)
          .toList(),
    );
  }
}

// ─── Service ───
class WifiLocalizationService {
  static final WifiLocalizationService _instance =
      WifiLocalizationService._internal();
  factory WifiLocalizationService() => _instance;

  late final Dio _dio;
  bool _permissionGranted = false;
  String _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
  DateTime? _lastScanStartedAt;
  // Minimum spacing between our scan STARTS. Kept short so floor transitions are
  // picked up quickly; the freshness gate still flags any cached batch the OS
  // returns, so a shorter gap cannot reintroduce the "cached looks fresh" bug.
  static const Duration _minFreshScanGap = Duration(seconds: 3);

  // ── FreshScanGate: detects when Android returns cached scan results ──
  String? _lastScanSignature;
  DateTime? _lastFreshAt; // when we last accepted a genuinely fresh scan
  // Authoritative staleness signal: the MAX per-AP hardware timestamp (µs since
  // boot, "last seen") in the latest batch. A genuinely fresh scan strictly
  // increases it; a recycled/cached batch returns the SAME max. More reliable
  // than the RSSI fingerprint (which noise can change without a real new scan).
  int? _curScanMaxTs; // max AP timestamp in the most recent scan() batch
  int? _lastScanMaxTs; // max AP timestamp of the last ACCEPTED fresh scan

  /// Signature of the last accepted (fresh) scan, for diagnostics.
  String? get lastSignature => _lastScanSignature;

  /// When the last genuinely fresh scan was accepted (null = none yet).
  DateTime? get lastFreshAt => _lastFreshAt;

  /// Public signature of a scan result (so callers can compare current vs last).
  String signatureOf(Map<String, double> readings) =>
      readings.isEmpty ? '' : _computeSignature(readings);

  WifiLocalizationService._internal() {
    _dio = Dio(BaseOptions(
      baseUrl: AppConstants.baseUrl,
      connectTimeout: const Duration(seconds: AppConstants.connectTimeout),
      receiveTimeout: const Duration(seconds: AppConstants.receiveTimeout),
      headers: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
    ));
  }

  // ═══════════════════════════════════════════════════
  // FreshScanGate
  // ═══════════════════════════════════════════════════

  /// Fingerprints a scan result using the top-10 BSSIDs + RSSI rounded to 2 dBm.
  String _computeSignature(Map<String, double> readings) {
    final sorted = readings.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted
        .take(10)
        .map((e) => '${e.key}:${(e.value / 2).round() * 2}')
        .join(',');
  }

  /// Returns true (and stores the new signature) if these readings differ from
  /// the last call — i.e., Android returned a genuinely new scan.
  /// Returns false when the OS recycled cached results.
  bool checkAndUpdateFreshness(Map<String, double> readings) {
    if (readings.isEmpty) return false;
    // PRIMARY: hardware timestamps (authoritative). A real new scan strictly
    // increases the max "last seen" timestamp; an equal/older max ⇒ the OS
    // recycled a cached batch ⇒ NOT fresh (ignore for floor transition).
    final ts = _curScanMaxTs;
    if (ts != null) {
      // EQUAL max ⇒ the OS recycled the same batch (cached) ⇒ not fresh. A
      // STRICTLY SMALLER max is only possible if the boot clock reset (device
      // reboot mid-session) — accept it and re-baseline rather than reject
      // forever. A larger max is a genuine new scan.
      if (_lastScanMaxTs != null && ts == _lastScanMaxTs!) return false; // cached
      _lastScanMaxTs = ts;
      _lastScanSignature = _computeSignature(readings); // keep in sync
      _lastFreshAt = DateTime.now();
      return true;
    }
    // This batch has NO timestamps. If the device has reported timestamps before,
    // a null batch CANNOT prove freshness (and the RSSI fingerprint can be flipped
    // by a few dBm of noise on a recycled batch) → do NOT accept it as a fresh
    // floor-transition fix.
    if (_lastScanMaxTs != null) return false;
    // FALLBACK (device never reports timestamps): RSSI-fingerprint compare.
    final sig = _computeSignature(readings);
    if (sig == _lastScanSignature) return false;
    _lastScanSignature = sig;
    _lastFreshAt = DateTime.now();
    return true;
  }

  /// Clears the stored signature so the next scan is always treated as fresh.
  /// Call this before a forced one-shot scan (e.g. refresh button, new session).
  void resetFreshnessGate() {
    _lastScanSignature = null;
    _lastScanMaxTs = null;
  }

  /// يبدأ session جديد (يمسح SmartDecider history في الـ backend)
  Future<void> newSession() async {
    _sessionId = DateTime.now().millisecondsSinceEpoch.toString();
    await _resetBackendSession();
  }

  Future<void> _resetBackendSession() async {
    try {
      await _dio.post(
        '/reset_session',
        queryParameters: {'session_id': _sessionId},
      );
    } catch (_) {
      // Fire-and-forget: navigation can continue even if backend reset fails.
    }
  }

  String get sessionId => _sessionId;

  // ═══════════════════════════════════════════════════
  // Permissions
  // ═══════════════════════════════════════════════════
  Future<bool> requestPermissions() async {
    if (_permissionGranted) return true;

    // Location مطلوبة للـ WiFi scan في Android
    final locationStatus = await Permission.locationWhenInUse.request();
    if (!locationStatus.isGranted) {
      debugPrint('[WiFi] Location permission denied');
      return false;
    }

    // تأكيد إمكانية الـ scan
    final canScan = await WiFiScan.instance.canStartScan();
    if (canScan != CanStartScan.yes) {
      debugPrint('[WiFi] canStartScan: $canScan');
      // مرات Android بيحدد throttling — نكمل ونأخذ آخر نتائج
    }

    _permissionGranted = true;
    return true;
  }

  Future<String> diagnose() async {
    final loc = await Permission.locationWhenInUse.status;
    final canScan = await WiFiScan.instance.canStartScan();
    final canGet = await WiFiScan.instance.canGetScannedResults();
    return 'Location: $loc | CanScan: $canScan | CanGet: $canGet';
  }

  // ═══════════════════════════════════════════════════
  // WiFi Scan
  // ═══════════════════════════════════════════════════
  /// يبدأ scan جديد ويرجع dict من BSSID → RSSI
  Future<Map<String, double>> scan() async {
    if (!_permissionGranted) {
      final ok = await requestPermissions();
      if (!ok) throw Exception('WiFi permission denied');
    }

    final lastScan = _lastScanStartedAt;
    if (lastScan != null) {
      final elapsed = DateTime.now().difference(lastScan);
      if (elapsed < _minFreshScanGap) {
        await Future.delayed(_minFreshScanGap - elapsed);
      }
    }

    final canStart = await WiFiScan.instance.canStartScan();

    // Wait for the OS to BROADCAST that new results are ready, instead of a
    // blind fixed delay. A real Android scan takes 2–4s; reading too early
    // (the old 1500ms) returns the previous, stale batch.
    final done = Completer<void>();
    final sub = WiFiScan.instance.onScannedResultsAvailable.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      if (canStart == CanStartScan.yes) {
        try {
          _lastScanStartedAt = DateTime.now();
          await WiFiScan.instance.startScan();
          await done.future.timeout(const Duration(seconds: 6));
        } catch (e) {
          debugPrint('[WiFi] startScan/results-wait: $e');
        }
      } else {
        debugPrint(
            '[WiFi] fresh scan not allowed: $canStart; using latest OS results');
        await Future.delayed(const Duration(milliseconds: 300));
      }
    } finally {
      await sub.cancel();
    }

    final canGet = await WiFiScan.instance.canGetScannedResults();
    if (canGet != CanGetScannedResults.yes) {
      throw Exception('Cannot get scan results: $canGet');
    }

    final results = await WiFiScan.instance.getScannedResults();
    final map = <String, double>{};
    int? maxTs; // newest per-AP hardware timestamp (µs since boot) in this batch
    for (final r in results) {
      final bssid = r.bssid.toLowerCase().trim();
      // Skip empty / null BSSIDs that some OEM ROMs return.
      if (bssid.isEmpty || bssid == '00:00:00:00:00:00') continue;
      final ts = r.timestamp; // µs since boot when this AP was last seen
      if (ts != null && (maxTs == null || ts > maxTs)) maxTs = ts;
      // نأخذ أعلى RSSI لو نفس الـ BSSID مكرر
      if (!map.containsKey(bssid) || r.level > map[bssid]!) {
        map[bssid] = r.level.toDouble();
      }
    }
    _curScanMaxTs = maxTs;
    return map;
  }

  /// Scans repeatedly until the OS returns readings whose signature differs
  /// from the last one we saw, or until [maxAttempts] is exhausted.
  ///
  /// Use this for the manual "Refresh" button: it prevents a throttled, cached
  /// batch from being silently localized as a brand-new fix. The returned
  /// readings are still usable even when stale — the caller should consult
  /// [checkAndUpdateFreshness] to decide how to label the result to the user.
  Future<Map<String, double>> scanFreshOrRetry({int maxAttempts = 3}) async {
    var readings = <String, double>{};
    for (var i = 0; i < maxAttempts; i++) {
      readings = await scan();
      // Fresh if EITHER the hardware timestamp advanced (authoritative) OR the
      // RSSI signature changed — same predicate as checkAndUpdateFreshness, so we
      // don't burn retries waiting for a signature change the timestamp already
      // proved fresh (stationary user, identical rounded RSSI).
      final tsFresh = _curScanMaxTs != null &&
          (_lastScanMaxTs == null || _curScanMaxTs! > _lastScanMaxTs!);
      if (readings.isNotEmpty &&
          (tsFresh || _computeSignature(readings) != _lastScanSignature)) {
        return readings; // genuinely new scan
      }
      if (i < maxAttempts - 1) {
        await Future.delayed(const Duration(seconds: 6));
      }
    }
    return readings; // exhausted → still stale; caller flags it as cached
  }

  // ═══════════════════════════════════════════════════
  // Send BSSID readings to server → localize
  // ═══════════════════════════════════════════════════
  Future<LocalizationResult> localizeBssid(
    Map<String, double> bssidReadings, {
    bool useSmoothing = false,
  }) async {
    if (bssidReadings.isEmpty) {
      throw Exception('No WiFi readings to send');
    }

    try {
      final response = await _dio.post(
        '/localize_bssid',
        data: {
          'bssid_readings': bssidReadings,
          'session_id': _sessionId,
          'use_smoothing': useSmoothing,
        },
      );
      return LocalizationResult.fromJson(response.data as Map<String, dynamic>);
    } on DioException catch (e) {
      if (e.response != null) {
        final data = e.response!.data;
        if (data is Map && data.containsKey('detail')) {
          throw 'Localization error: ${data['detail']}';
        }
      }
      throw 'Network error: ${e.message}';
    }
  }

  // ═══════════════════════════════════════════════════
  // Scan + Localize (الـ shortcut الرئيسي)
  // ═══════════════════════════════════════════════════
  Future<LocalizationResult> scanAndLocalize(
      {bool useSmoothing = false}) async {
    final readings = await scan();
    if (readings.isEmpty) {
      throw Exception('No WiFi networks found nearby');
    }
    return await localizeBssid(readings, useSmoothing: useSmoothing);
  }
}
