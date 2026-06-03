import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/room.dart';
import '../models/navigation_path.dart';
import '../services/api_service.dart';
import '../services/wifi_localization_service.dart';
import '../services/pdr_service.dart';
import '../services/compass_service.dart';

// ═══════════════════════════════════════════════════
// State
// ═══════════════════════════════════════════════════
enum NavigationMode { manual, live }

class NavigationState {
  final NavigationMode mode;

  final Room? userLocation;
  final double? liveX;
  final double? liveY;
  final int? liveFloor;
  final String? liveZone;
  final double? liveConfidence;
  final bool liveSmoothed;

  // PDR-tracked marker position (pixel coords on the floor map)
  final double? markerPx;
  final double? markerPy;
  final int pdrSteps;

  final Room? destination;
  final NavigationPath? path;
  final bool isCalculating;
  final bool isScanning;
  final bool isRerouting;
  final String? error;
  final int scanCount;
  final String? scanStatus;

  NavigationState({
    this.mode = NavigationMode.manual,
    this.userLocation,
    this.liveX,
    this.liveY,
    this.liveFloor,
    this.liveZone,
    this.liveConfidence,
    this.liveSmoothed = false,
    this.markerPx,
    this.markerPy,
    this.pdrSteps = 0,
    this.destination,
    this.path,
    this.isCalculating = false,
    this.isScanning = false,
    this.isRerouting = false,
    this.error,
    this.scanCount = 0,
    this.scanStatus,
  });

  NavigationState copyWith({
    NavigationMode? mode,
    Room? userLocation,
    double? liveX,
    double? liveY,
    int? liveFloor,
    String? liveZone,
    double? liveConfidence,
    bool? liveSmoothed,
    double? markerPx,
    double? markerPy,
    int? pdrSteps,
    Room? destination,
    NavigationPath? path,
    bool? isCalculating,
    bool? isScanning,
    bool? isRerouting,
    String? error,
    int? scanCount,
    String? scanStatus,
    bool clearError = false,
    bool clearPath = false,
    bool clearUserLocation = false,
    bool clearLive = false,
    bool clearMarker = false,
  }) {
    return NavigationState(
      mode: mode ?? this.mode,
      userLocation:
          clearUserLocation ? null : (userLocation ?? this.userLocation),
      liveX: clearLive ? null : (liveX ?? this.liveX),
      liveY: clearLive ? null : (liveY ?? this.liveY),
      liveFloor: clearLive ? null : (liveFloor ?? this.liveFloor),
      liveZone: clearLive ? null : (liveZone ?? this.liveZone),
      liveConfidence:
          clearLive ? null : (liveConfidence ?? this.liveConfidence),
      liveSmoothed: liveSmoothed ?? this.liveSmoothed,
      markerPx: clearMarker ? null : (markerPx ?? this.markerPx),
      markerPy: clearMarker ? null : (markerPy ?? this.markerPy),
      pdrSteps: clearMarker ? 0 : (pdrSteps ?? this.pdrSteps),
      destination: destination ?? this.destination,
      path: clearPath ? null : (path ?? this.path),
      isCalculating: isCalculating ?? this.isCalculating,
      isScanning: isScanning ?? this.isScanning,
      isRerouting: isRerouting ?? this.isRerouting,
      error: clearError ? null : (error ?? this.error),
      scanCount: scanCount ?? this.scanCount,
      scanStatus: scanStatus ?? this.scanStatus,
    );
  }

  bool get hasLocation {
    if (mode == NavigationMode.manual) return userLocation != null;
    return liveX != null && liveY != null && liveFloor != null;
  }

  bool get isReady => hasLocation && destination != null;

  double? get currentX =>
      mode == NavigationMode.manual ? userLocation?.x : liveX;
  double? get currentY =>
      mode == NavigationMode.manual ? userLocation?.y : liveY;
  int? get currentFloor =>
      mode == NavigationMode.manual ? userLocation?.floor : liveFloor;
}

// ═══════════════════════════════════════════════════
// Notifier
// ═══════════════════════════════════════════════════
class NavigationNotifier extends StateNotifier<NavigationState> {
  final ApiService _api;
  final WifiLocalizationService _wifi;
  final PdrService _pdr = PdrService();
  final CompassService _compass = CompassService();

  // Fixed rotation between the magnetic-compass frame and the map-pixel frame,
  // captured on the first step of a route (radians). Lets us tell "forward"
  // from "backward" along the path. Null until calibrated.
  double? _headingOffset;

  // ── PDR calibration ──
  static const double _defaultPixelsPerMeter = 50.0;
  static const double _maxStepPixels = 20.0;

  // ── WiFi scanning strategy ──
  // Background scanner requests scans every 8s, but GNN only runs on fresh ones.
  // Android throttles to ~1 fresh scan/minute so GNN corrections are naturally ~60s apart.
  static const Duration _backgroundScanInterval = Duration(seconds: 8);
  static const Duration _maxCorrectionAge = Duration(seconds: 90);
  static const int _stepsPerScanTrigger = 25;
  static const Duration _idleScanTrigger = Duration(seconds: 10);

  // ── GNN correction thresholds (metres along the route) ──
  static const double _ignoreThresholdM = 1.5;
  static const double _softCorrectionMaxM = 4.0;
  static const double _strongCorrectionMaxM = 7.5;

  // ── Off-route detection ──
  // Perpendicular distance from path > 2.5 m confirmed twice → reroute.
  static const double _offRouteThresholdM = 2.5;
  static const int _offRouteConfirmations = 2;

  // ── Path tracking ──
  double _totalPathLen = 0.0;
  double _walkedPathPx = 0.0;
  double _pixelsPerMeter = _defaultPixelsPerMeter;

  // ── WiFi + PDR coordination ──
  int _stepsSinceLastScan = 0;
  DateTime? _lastWifiCorrectionAt;
  DateTime? _lastStepAt;
  int _consecutiveOffRouteCount = 0;
  bool _rerouteInFlight = false;
  bool _scanInFlight = false;

  Timer? _backgroundScanTimer;
  Timer? _idleCheckTimer;

  NavigationNotifier(this._api, this._wifi) : super(NavigationState());

  // ═══════════════════════════════════════════════════
  // Mode switching
  // ═══════════════════════════════════════════════════
  void setMode(NavigationMode mode) {
    if (state.mode == mode) return;
    _stopAllTimers();
    _pdr.stop();
    _resetTrackingState();
    state = state.copyWith(
      mode: mode,
      clearError: true,
      clearPath: true,
      clearUserLocation: true,
      clearLive: true,
      clearMarker: true,
      isRerouting: false,
      scanStatus: null,
      scanCount: 0,
    );
  }

  // ═══════════════════════════════════════════════════
  // Destination
  // ═══════════════════════════════════════════════════
  void setDestination(Room dest) {
    state = state.copyWith(destination: dest, clearError: true, clearPath: true);
  }

  // ═══════════════════════════════════════════════════
  // Manual mode
  // ═══════════════════════════════════════════════════
  void setUserLocation(Room location) {
    _stopAllTimers();
    _pdr.stop();
    _resetTrackingState();
    state = state.copyWith(
      mode: NavigationMode.manual,
      userLocation: location,
      clearPath: true,
      clearError: true,
      clearLive: true,
      clearMarker: true,
      isRerouting: false,
    );
  }

  // ═══════════════════════════════════════════════════
  // Live mode
  // ═══════════════════════════════════════════════════
  Future<bool> startLiveMode() async {
    // Stop any previously running timers / PDR before (re)starting.
    _stopAllTimers();
    _pdr.stop();
    _resetTrackingState();

    state = state.copyWith(
      mode: NavigationMode.live,
      isScanning: true,
      scanStatus: 'Requesting permissions...',
      clearError: true,
      clearLive: true,
      isRerouting: false,
    );

    final hasPerms = await _wifi.requestPermissions();
    if (!hasPerms) {
      state = state.copyWith(
        isScanning: false,
        error: 'Location permission denied. Cannot scan WiFi.',
        scanStatus: null,
      );
      return false;
    }

    await _wifi.newSession();
    // Reset gate so the very first scan is always treated as fresh.
    _wifi.resetFreshnessGate();

    state = state.copyWith(scanStatus: 'First WiFi scan...');

    try {
      final readings = await _wifi.scan();
      // Store initial signature so subsequent scans can be compared.
      _wifi.checkAndUpdateFreshness(readings);

      if (readings.isEmpty) throw Exception('No WiFi networks found nearby');

      final result = await _wifi.localizeBssid(readings, useSmoothing: false);
      state = state.copyWith(
        liveX: result.x,
        liveY: result.y,
        liveFloor: result.floor,
        liveZone: result.location,
        liveConfidence: result.confidence,
        liveSmoothed: result.smoothed,
        scanCount: 1,
        scanStatus:
            '✓ ${result.location} (${(result.confidence * 100).toInt()}%)',
        clearError: true,
      );
      _lastWifiCorrectionAt = DateTime.now();

      if (state.destination != null) {
        await calculatePath();
      }
    } catch (e) {
      debugPrint('[Live] First scan failed: $e');
      state = state.copyWith(
        isScanning: false,
        error: e.toString(),
        scanStatus: null,
      );
      return false;
    }

    _startBackgroundScanner();
    _startIdleChecker();

    state = state.copyWith(isScanning: false);
    return true;
  }

  // One-shot location refresh (pauses all tracking, does a single forced scan).
  Future<bool> refreshCurrentLocationOnce() async {
    if (_scanInFlight) {
      state = state.copyWith(scanStatus: 'Scan already running...');
      return false;
    }
    _stopAllTimers();
    _pdr.stop();
    _resetTrackingState();

    state = state.copyWith(
      mode: NavigationMode.live,
      isScanning: true,
      scanStatus: 'Refreshing location...',
      scanCount: 0,
      clearError: true,
      clearLive: true,
      clearMarker: true,
      isRerouting: false,
    );

    final hasPerms = await _wifi.requestPermissions();
    if (!hasPerms) {
      state = state.copyWith(
        isScanning: false,
        error: 'Location permission denied. Cannot scan WiFi.',
        scanStatus: null,
      );
      return false;
    }

    _scanInFlight = true;
    try {
      await _wifi.newSession();
      // Do NOT reset the freshness gate here. Resetting it makes Android's
      // throttled, cached scan look "new", so the GNN re-runs on identical
      // data and returns the SAME previous location (Test 8: 86% cached).
      // Instead, retry for a genuinely fresh scan and, if the OS refuses,
      // surface that the reading is cached rather than faking a new fix.
      final readings = await _wifi.scanFreshOrRetry(maxAttempts: 3);
      final isFresh = _wifi.checkAndUpdateFreshness(readings);
      if (readings.isEmpty) throw Exception('No WiFi networks found nearby');

      final result = await _wifi.localizeBssid(readings, useSmoothing: false);
      state = state.copyWith(
        liveX: result.x,
        liveY: result.y,
        liveFloor: result.floor,
        liveZone: result.location,
        liveConfidence: result.confidence,
        liveSmoothed: result.smoothed,
        scanCount: 1,
        scanStatus: isFresh
            ? '✓ ${result.location} (${(result.confidence * 100).toInt()}%)'
            : '⚠ Cached Wi-Fi (Android throttled) — ${result.location}',
        clearError: true,
      );
      _lastWifiCorrectionAt = DateTime.now();
      _stepsSinceLastScan = 0;

      // Correct marker position if a path already exists (no rerouting here).
      if (state.path != null &&
          result.confidence >= 0.55 &&
          result.sourcePx != null &&
          result.sourcePy != null) {
        final proj = _projectPointToPathDistance(
          result.sourcePx!,
          result.sourcePy!,
          result.floor,
        );
        if (proj != null) {
          final diffM =
              (proj.pathDistancePx - _walkedPathPx).abs() / _pixelsPerMeter;
          if (diffM >= _ignoreThresholdM && diffM <= _strongCorrectionMaxM) {
            _walkedPathPx +=
                (proj.pathDistancePx - _walkedPathPx) * 0.5;
            final pos = _positionOnPath(_walkedPathPx);
            if (pos != null) {
              state = state.copyWith(markerPx: pos.$1, markerPy: pos.$2);
            }
          }
        }
      }

      state = state.copyWith(isScanning: false);
      return true;
    } catch (e) {
      debugPrint('[Live] Refresh failed: $e');
      state = state.copyWith(
        isScanning: false,
        scanStatus: 'Scan failed: ${e.toString().split("\n").first}',
        error: e.toString(),
      );
      return false;
    } finally {
      _scanInFlight = false;
    }
  }

  // ═══════════════════════════════════════════════════
  // Background WiFi scanner
  // ═══════════════════════════════════════════════════
  void _startBackgroundScanner() {
    _backgroundScanTimer?.cancel();
    _backgroundScanTimer =
        Timer.periodic(_backgroundScanInterval, (_) async {
      if (state.mode != NavigationMode.live) {
        _stopAllTimers();
        return;
      }
      final age = _lastWifiCorrectionAt == null
          ? null
          : DateTime.now().difference(_lastWifiCorrectionAt!);
      if (age != null && age >= _maxCorrectionAge) {
        debugPrint(
          '[Nav] No fresh WiFi correction for ${age.inSeconds}s '
          '— PDR drift may be accumulating.',
        );
      }
      await _tryWifiCorrection();
    });
  }

  // Checks every 5 s whether the user has been stationary for ≥10 s.
  void _startIdleChecker() {
    _idleCheckTimer?.cancel();
    _idleCheckTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (state.mode != NavigationMode.live || state.path == null) return;
      final last = _lastStepAt;
      if (last == null) return;
      final idle = DateTime.now().difference(last);
      if (idle >= _idleScanTrigger) {
        _lastStepAt = null; // prevent repeated triggers
        debugPrint('[Nav] Idle ${idle.inSeconds}s — triggering WiFi scan');
        await _tryWifiCorrection();
      }
    });
  }

  void _stopAllTimers() {
    _backgroundScanTimer?.cancel();
    _backgroundScanTimer = null;
    _idleCheckTimer?.cancel();
    _idleCheckTimer = null;
  }

  // ═══════════════════════════════════════════════════
  // WiFi scan + FreshScanGate + GNN correction
  // ═══════════════════════════════════════════════════
  Future<void> _tryWifiCorrection() async {
    if (_scanInFlight || _rerouteInFlight) return;
    if (state.mode != NavigationMode.live) return;

    _scanInFlight = true;
    try {
      final readings = await _wifi.scan();

      final isFresh = _wifi.checkAndUpdateFreshness(readings);
      if (!isFresh) {
        debugPrint('[WiFi] Stale scan (cached) — skipping GNN');
        return;
      }
      if (readings.isEmpty) return;

      debugPrint('[WiFi] Fresh scan — running GNN localization');
      final result = await _wifi.localizeBssid(readings, useSmoothing: true);
      _applyGnnResult(result);
    } catch (e) {
      debugPrint('[WiFi] Correction scan failed: $e');
    } finally {
      _scanInFlight = false;
    }
  }

  // ─── Apply GNN result: update location state + smooth path correction ───
  void _applyGnnResult(LocalizationResult result) {
    final previousFloor = state.liveFloor;

    state = state.copyWith(
      liveX: result.x,
      liveY: result.y,
      liveFloor: result.floor,
      liveZone: result.location,
      liveConfidence: result.confidence,
      liveSmoothed: result.smoothed,
      scanCount: state.scanCount + 1,
      scanStatus:
          '✓ ${result.location} (${(result.confidence * 100).toInt()}%)',
      clearError: true,
    );
    _lastWifiCorrectionAt = DateTime.now();
    _stepsSinceLastScan = 0;

    final path = state.path;
    if (path == null || path.path.isEmpty) return;

    // Floor change → reroute immediately.
    if (previousFloor != null &&
        previousFloor != result.floor &&
        result.confidence >= 0.65) {
      debugPrint(
          '[Nav] Floor change $previousFloor→${result.floor} — rerouting');
      _scheduleReroute(result);
      return;
    }

    if (result.confidence < 0.55 ||
        result.sourcePx == null ||
        result.sourcePy == null) {
      return;
    }

    final proj = _projectPointToPathDistance(
      result.sourcePx!,
      result.sourcePy!,
      result.floor,
    );
    if (proj == null) return;

    final perpDistM = proj.distancePx / _pixelsPerMeter;
    final pathDiffM =
        (proj.pathDistancePx - _walkedPathPx).abs() / _pixelsPerMeter;

    // ── Off-route check (perpendicular distance from path) ──
    // Two consecutive readings beyond the threshold trigger a reroute.
    if (perpDistM > _offRouteThresholdM && result.confidence >= 0.65) {
      _consecutiveOffRouteCount++;
      debugPrint(
        '[Nav] Off-route #$_consecutiveOffRouteCount: '
        '${perpDistM.toStringAsFixed(1)} m from path',
      );
      if (_consecutiveOffRouteCount >= _offRouteConfirmations) {
        _consecutiveOffRouteCount = 0;
        _scheduleReroute(result);
      }
      return;
    }
    _consecutiveOffRouteCount = 0;

    // ── Path-distance correction ──
    // Small differences are noise; large differences are suspicious.
    if (pathDiffM < _ignoreThresholdM) return;

    final double weight;
    if (pathDiffM <= _softCorrectionMaxM) {
      // Scale weight 0.15→0.30 across the soft range.
      weight = 0.15 +
          (pathDiffM - _ignoreThresholdM) /
              (_softCorrectionMaxM - _ignoreThresholdM) *
              0.15;
    } else if (pathDiffM <= _strongCorrectionMaxM &&
        result.confidence >= 0.70) {
      weight = 0.50;
    } else {
      debugPrint(
        '[Nav] Correction rejected: ${pathDiffM.toStringAsFixed(1)} m diff, '
        'conf=${result.confidence.toStringAsFixed(2)}',
      );
      return;
    }

    _walkedPathPx +=
        (proj.pathDistancePx - _walkedPathPx) * weight.clamp(0.05, 0.55);
    final pos = _positionOnPath(_walkedPathPx);
    if (pos != null) {
      state = state.copyWith(markerPx: pos.$1, markerPy: pos.$2);
    }
  }

  // ── Recalculate route from the GNN-reported position ──
  void _scheduleReroute(LocalizationResult result) {
    if (_rerouteInFlight) return;
    _rerouteInFlight = true;
    state = state.copyWith(
      isRerouting: true,
      scanStatus: 'Off route — recalculating...',
      liveX: result.x,
      liveY: result.y,
      liveFloor: result.floor,
      liveZone: result.location,
    );
    calculatePath().whenComplete(() {
      _rerouteInFlight = false;
      state = state.copyWith(isRerouting: false);
    });
  }

  // ═══════════════════════════════════════════════════
  // Calculate path
  // ═══════════════════════════════════════════════════
  Future<void> calculatePath() async {
    if (!state.isReady) return;

    final ux = state.currentX!;
    final uy = state.currentY!;
    final uf = state.currentFloor!;

    String? sourceZone;
    if (state.mode == NavigationMode.manual && state.userLocation != null) {
      final rn = state.userLocation!.roomNumber;
      if (rn != null) sourceZone = 'Room$rn';
    } else if (state.mode == NavigationMode.live && state.liveZone != null) {
      sourceZone = state.liveZone;
    }
    final destRn = state.destination!.roomNumber;
    final destZone = destRn != null ? 'Room$destRn' : null;

    _pdr.stop();
    _totalPathLen = 0.0;
    _walkedPathPx = 0.0;
    _pixelsPerMeter = _defaultPixelsPerMeter;
    _consecutiveOffRouteCount = 0;
    _stepsSinceLastScan = 0;

    state = state.copyWith(
      isCalculating: true,
      clearError: true,
      clearPath: true,
      clearMarker: true,
    );

    try {
      final path = await _api.navigate(
        userX: ux,
        userY: uy,
        userFloor: uf,
        destRoomId: state.destination!.id,
        destX: state.destination!.x,
        destY: state.destination!.y,
        destFloor: state.destination!.floor,
        sourceZone: sourceZone,
        destZone: destZone,
      );

      if (path.success && path.path.isNotEmpty) {
        final floor = uf;
        final pts = path.path.where((p) => p.floor == floor).toList();
        _totalPathLen = 0.0;
        for (int i = 0; i < pts.length - 1; i++) {
          final dx = pts[i + 1].x - pts[i].x;
          final dy = pts[i + 1].y - pts[i].y;
          _totalPathLen += sqrt(dx * dx + dy * dy);
        }
        final fullPathLenPx = _pathLengthPx(path.path);
        _pixelsPerMeter = path.distance > 0 && fullPathLenPx > 0
            ? (fullPathLenPx / path.distance)
                .clamp(25.0, _defaultPixelsPerMeter)
                .toDouble()
            : _defaultPixelsPerMeter;

        final startPt = pts.isNotEmpty ? pts.first : path.path.first;
        state = state.copyWith(
          path: path,
          isCalculating: false,
          markerPx: startPt.x,
          markerPy: startPt.y,
        );

        _pdr.resetSteps();
        _lastWifiCorrectionAt = DateTime.now();
        _headingOffset = null; // recalibrate heading for the new route
        _compass.start(); // heading-aware PDR
        if (!_pdr.running) _pdr.start(_onPdrStep);
      } else {
        state = state.copyWith(
          path: path,
          isCalculating: false,
          error: path.success ? null : (path.error ?? 'Failed to calculate path'),
        );
      }
    } catch (e) {
      state = state.copyWith(isCalculating: false, error: e.toString());
    }
  }

  // ═══════════════════════════════════════════════════
  // PDR step handler
  // ═══════════════════════════════════════════════════
  void _onPdrStep(PdrStep step) {
    _lastStepAt = DateTime.now();
    _stepsSinceLastScan++;

    // Pixels travelled this step. The stride model already bounds the metres,
    // so only guard against absurd values — don't truncate a normal long
    // stride (the old clamp(8,20) silently dropped up to ~35% on high-res maps).
    final stepPx = (step.stepLengthMeters * _pixelsPerMeter)
        .clamp(0.0, _maxStepPixels * 2)
        .toDouble();

    // ── Direction-aware advance ──
    // Compare the user's heading (compass, rotated into the map frame) against
    // the forward tangent of the route: advance when aligned, hold on a turn,
    // reverse when walking back. Falls back to forward-only when the compass
    // has no reliable fix (no regression on weak-magnetometer devices).
    double signed = stepPx;
    final tangent = _pathHeadingAt(_walkedPathPx);
    if (_compass.hasFix && tangent != null) {
      _headingOffset ??= tangent - _compass.headingRad; // calibrate on 1st step
      final userHeading = _compass.headingRad + _headingOffset!;
      final diff = _angDiff(userHeading, tangent); // 0 = aligned … π = opposite
      if (diff > 2.36) {
        signed = -stepPx; // > ~135° → walking back along the route
      } else if (diff > 1.05) {
        signed = 0.0; // ~60–135° → turning / sideways → don't advance
      }
    }

    _walkedPathPx = _totalPathLen > 0
        ? (_walkedPathPx + signed).clamp(0.0, _totalPathLen).toDouble()
        : (_walkedPathPx + signed);

    final pos = _positionOnPath(_walkedPathPx);
    if (pos != null) {
      state = state.copyWith(
          markerPx: pos.$1, markerPy: pos.$2, pdrSteps: step.totalSteps);
    } else {
      state = state.copyWith(pdrSteps: step.totalSteps);
    }

    // After every _stepsPerScanTrigger steps, request a WiFi correction.
    if (_stepsSinceLastScan >= _stepsPerScanTrigger && !_scanInFlight) {
      _stepsSinceLastScan = 0;
      _tryWifiCorrection();
    }
  }

  // ═══════════════════════════════════════════════════
  // Helpers
  // ═══════════════════════════════════════════════════
  void _resetTrackingState() {
    _totalPathLen = 0.0;
    _walkedPathPx = 0.0;
    _pixelsPerMeter = _defaultPixelsPerMeter;
    _stepsSinceLastScan = 0;
    _lastWifiCorrectionAt = null;
    _lastStepAt = null;
    _consecutiveOffRouteCount = 0;
    _rerouteInFlight = false;
    _scanInFlight = false;
    _compass.stop();
    _headingOffset = null;
  }

  double _pathLengthPx(List<PathPoint> pts) {
    var length = 0.0;
    for (int i = 0; i < pts.length - 1; i++) {
      if (pts[i].floor != pts[i + 1].floor) continue;
      final dx = pts[i + 1].x - pts[i].x;
      final dy = pts[i + 1].y - pts[i].y;
      length += sqrt(dx * dx + dy * dy);
    }
    return length;
  }

  ({double pathDistancePx, double distancePx})? _projectPointToPathDistance(
    double x,
    double y,
    int floor,
  ) {
    final path = state.path;
    if (path == null || path.path.isEmpty) return null;
    final pts = path.path.where((p) => p.floor == floor).toList();
    if (pts.length < 2) return null;

    var bestPathDistance = 0.0;
    var bestDistance = double.infinity;
    var cumulative = 0.0;

    for (int i = 0; i < pts.length - 1; i++) {
      final ax = pts[i].x, ay = pts[i].y;
      final bx = pts[i + 1].x, by = pts[i + 1].y;
      final dx = bx - ax, dy = by - ay;
      final segLen2 = dx * dx + dy * dy;
      final segLen = sqrt(segLen2);
      final t = segLen2 > 0
          ? (((x - ax) * dx + (y - ay) * dy) / segLen2).clamp(0.0, 1.0).toDouble()
          : 0.0;
      final px = ax + t * dx, py = ay + t * dy;
      final d = sqrt(pow(px - x, 2) + pow(py - y, 2));
      if (d < bestDistance) {
        bestDistance = d;
        bestPathDistance = cumulative + segLen * t;
      }
      cumulative += segLen;
    }

    return (pathDistancePx: bestPathDistance, distancePx: bestDistance);
  }

  (double, double)? _positionOnPath(double targetDistPx) {
    final path = state.path;
    if (path == null || path.path.isEmpty) return null;
    final floor = state.liveFloor ?? state.userLocation?.floor ?? 0;
    final pts = path.path.where((p) => p.floor == floor).toList();
    if (pts.isEmpty) return null;

    double cum = 0.0;
    for (int i = 0; i < pts.length - 1; i++) {
      final dx = pts[i + 1].x - pts[i].x;
      final dy = pts[i + 1].y - pts[i].y;
      final seg = sqrt(dx * dx + dy * dy);
      if (cum + seg >= targetDistPx) {
        final t = seg > 0 ? (targetDistPx - cum) / seg : 0.0;
        return (pts[i].x + t * dx, pts[i].y + t * dy);
      }
      cum += seg;
    }
    return (pts.last.x, pts.last.y);
  }

  // Forward tangent (radians, map frame) of the route segment located at the
  // given cumulative distance along the path. Used for direction-aware PDR.
  double? _pathHeadingAt(double targetDistPx) {
    final path = state.path;
    if (path == null || path.path.isEmpty) return null;
    final floor = state.liveFloor ?? state.userLocation?.floor ?? 0;
    final pts = path.path.where((p) => p.floor == floor).toList();
    if (pts.length < 2) return null;

    double cum = 0.0;
    for (int i = 0; i < pts.length - 1; i++) {
      final dx = pts[i + 1].x - pts[i].x;
      final dy = pts[i + 1].y - pts[i].y;
      final seg = sqrt(dx * dx + dy * dy);
      if (cum + seg >= targetDistPx || i == pts.length - 2) {
        if (dx == 0 && dy == 0) return null;
        return atan2(dy, dx);
      }
      cum += seg;
    }
    return null;
  }

  // Smallest absolute angle between two headings, in radians [0, π].
  double _angDiff(double a, double b) {
    var d = (a - b).abs() % (2 * pi);
    return d > pi ? 2 * pi - d : d;
  }

  // ═══════════════════════════════════════════════════
  // Reset
  // ═══════════════════════════════════════════════════
  void reset() {
    _stopAllTimers();
    _pdr.stop();
    _resetTrackingState();
    state = NavigationState();
  }

  @override
  void dispose() {
    _stopAllTimers();
    _pdr.stop();
    _compass.stop();
    super.dispose();
  }
}

// ═══════════════════════════════════════════════════
// Provider
// ═══════════════════════════════════════════════════
final navigationProvider =
    StateNotifierProvider<NavigationNotifier, NavigationState>((ref) {
  return NavigationNotifier(ApiService(), WifiLocalizationService());
});
