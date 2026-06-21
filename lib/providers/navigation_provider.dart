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
import '../services/fusion_engine.dart';
import '../services/walkable_graph.dart';
import '../config/map_calibration.dart';
import '../config/floor_config.dart';

// ═══════════════════════════════════════════════════
// State
// ═══════════════════════════════════════════════════
enum NavigationMode { manual, live }

/// What last moved the user marker — surfaced in the live debug overlay so the
/// user can tell PDR motion apart from a Wi-Fi correction.
enum CorrectionSource { none, pdr, wifiFresh }

/// Where the marker currently sits relative to the typed walkable graph.
/// Round-1: DIAGNOSTIC ONLY (shown in the overlay so the user can verify the
/// classifier before Round-2 corridor-assist movement is enabled).
enum LocationContext { open, hCorridor, vCorridor, junction, stairs }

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

  // ── Live tracking diagnostics / fusion display ──
  final double? liveHeadingDeg; // CALIBRATED map heading (0 = image-up) = "FIT"
  final double? displayHeadingDeg; // smoothed heading shown by the arrow
  final double? movementHeadingDeg; // heading actually used to move the marker
  final double? rawMagneticDeg; // raw compass heading (0 = magnetic north) [debug]
  final bool headingUsingTable; // Test-13 calibration table currently applied
  final bool headingUsingLinearFit; // table corrected by robust linear fit
  final bool headingCalibrated; // any heading calibration is set
  final double? mapHeadingDeg; // map heading BEFORE the fine-tune offset [log]
  final double headingOffsetDeg; // fine-tune offset added to the map heading
  final bool graphSnap; // RAIL mode: movement constrained to the nav graph
  // ── Corridor/graph diagnostics (Round-1: read-only, no movement change) ──
  final double? prePx; // marker X after the PDR step, BEFORE the wall constraint
  final double? prePy; // marker Y after the PDR step, BEFORE the wall constraint
  final LocationContext locationContext; // corridor / junction / open / stairs
  final double? corridorDistPx; // distance to nearest corridor centreline (px)
  final bool corridorAssistWouldApply; // would corridor-assist engage here?
  final bool markerStuckAtWall; // step cancelled by the wall → marker not advancing
  final bool markerRecovering; // anti-stuck recovery glided along the corridor
  final bool nearStairs; // marker inside a stairs/elevator floor-transition zone
  final double? offRouteDistanceM; // perpendicular distance to route (metres)
  final CorrectionSource lastCorrectionSource; // what last moved the marker
  final bool? lastScanFresh; // last Wi-Fi scan fresh? (null = none yet)
  final double distSinceFixPx; // PDR path length since last Wi-Fi fix (pixels)
  final int pdrAppliedSteps; // steps that actually moved the fused marker
  final double lastStepAppliedPx; // marker movement of the last step (pixels)
  final bool lastStepSnapped; // was the last step pulled back by map-matching?

  final Room? destination;
  final NavigationPath? path;
  final bool isCalculating;
  final bool isScanning;
  final bool isRerouting;
  final String? error;
  final int scanCount;
  final String? scanStatus;

  /// True once the marker has reached the corridor node nearest the destination
  /// door. The route is still DRAWN to the door, but the marker rails on the
  /// corridor only (never onto the door stub), so it stops here. Drives the
  /// "you have arrived" message. Resets when the path/marker is cleared.
  final bool arrivedAtDestination;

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
    this.liveHeadingDeg,
    this.displayHeadingDeg,
    this.movementHeadingDeg,
    this.rawMagneticDeg,
    this.headingUsingTable = false,
    this.headingUsingLinearFit = false,
    this.headingCalibrated = false,
    this.mapHeadingDeg,
    this.headingOffsetDeg = 0,
    this.graphSnap = true,
    this.prePx,
    this.prePy,
    this.locationContext = LocationContext.open,
    this.corridorDistPx,
    this.corridorAssistWouldApply = false,
    this.markerStuckAtWall = false,
    this.markerRecovering = false,
    this.nearStairs = false,
    this.offRouteDistanceM,
    this.lastCorrectionSource = CorrectionSource.none,
    this.lastScanFresh,
    this.distSinceFixPx = 0,
    this.pdrAppliedSteps = 0,
    this.lastStepAppliedPx = 0,
    this.lastStepSnapped = false,
    this.destination,
    this.path,
    this.isCalculating = false,
    this.isScanning = false,
    this.isRerouting = false,
    this.error,
    this.scanCount = 0,
    this.scanStatus,
    this.arrivedAtDestination = false,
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
    double? liveHeadingDeg,
    double? displayHeadingDeg,
    double? movementHeadingDeg,
    double? rawMagneticDeg,
    bool? headingUsingTable,
    bool? headingUsingLinearFit,
    bool? headingCalibrated,
    double? mapHeadingDeg,
    double? headingOffsetDeg,
    bool? graphSnap,
    double? prePx,
    double? prePy,
    LocationContext? locationContext,
    double? corridorDistPx,
    bool? corridorAssistWouldApply,
    bool? markerStuckAtWall,
    bool? markerRecovering,
    bool? nearStairs,
    double? offRouteDistanceM,
    CorrectionSource? lastCorrectionSource,
    bool? lastScanFresh,
    double? distSinceFixPx,
    int? pdrAppliedSteps,
    double? lastStepAppliedPx,
    bool? lastStepSnapped,
    Room? destination,
    NavigationPath? path,
    bool? isCalculating,
    bool? isScanning,
    bool? isRerouting,
    String? error,
    int? scanCount,
    String? scanStatus,
    bool? arrivedAtDestination,
    bool clearError = false,
    bool clearPath = false,
    bool clearUserLocation = false,
    bool clearLive = false,
    bool clearMarker = false,
    bool clearOffRoute = false,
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
      liveHeadingDeg:
          clearLive ? null : (liveHeadingDeg ?? this.liveHeadingDeg),
      displayHeadingDeg:
          clearLive ? null : (displayHeadingDeg ?? this.displayHeadingDeg),
      movementHeadingDeg:
          clearLive ? null : (movementHeadingDeg ?? this.movementHeadingDeg),
      rawMagneticDeg: clearLive ? null : (rawMagneticDeg ?? this.rawMagneticDeg),
      headingUsingTable:
          clearLive ? false : (headingUsingTable ?? this.headingUsingTable),
      headingUsingLinearFit: clearLive
          ? false
          : (headingUsingLinearFit ?? this.headingUsingLinearFit),
      headingCalibrated:
          clearLive ? false : (headingCalibrated ?? this.headingCalibrated),
      mapHeadingDeg: clearLive ? null : (mapHeadingDeg ?? this.mapHeadingDeg),
      headingOffsetDeg: headingOffsetDeg ?? this.headingOffsetDeg,
      graphSnap: graphSnap ?? this.graphSnap,
      prePx: (clearLive || clearMarker) ? null : (prePx ?? this.prePx),
      prePy: (clearLive || clearMarker) ? null : (prePy ?? this.prePy),
      locationContext: (clearLive || clearMarker)
          ? LocationContext.open
          : (locationContext ?? this.locationContext),
      corridorDistPx: (clearLive || clearMarker)
          ? null
          : (corridorDistPx ?? this.corridorDistPx),
      corridorAssistWouldApply: (clearLive || clearMarker)
          ? false
          : (corridorAssistWouldApply ?? this.corridorAssistWouldApply),
      markerStuckAtWall: (clearLive || clearMarker)
          ? false
          : (markerStuckAtWall ?? this.markerStuckAtWall),
      markerRecovering: (clearLive || clearMarker)
          ? false
          : (markerRecovering ?? this.markerRecovering),
      nearStairs:
          (clearLive || clearMarker) ? false : (nearStairs ?? this.nearStairs),
      offRouteDistanceM: (clearLive || clearOffRoute)
          ? null
          : (offRouteDistanceM ?? this.offRouteDistanceM),
      lastCorrectionSource: clearLive
          ? CorrectionSource.none
          : (lastCorrectionSource ?? this.lastCorrectionSource),
      lastScanFresh: clearLive ? null : (lastScanFresh ?? this.lastScanFresh),
      distSinceFixPx: (clearLive || clearMarker)
          ? 0
          : (distSinceFixPx ?? this.distSinceFixPx),
      pdrAppliedSteps: clearMarker ? 0 : (pdrAppliedSteps ?? this.pdrAppliedSteps),
      lastStepAppliedPx:
          clearMarker ? 0 : (lastStepAppliedPx ?? this.lastStepAppliedPx),
      lastStepSnapped: clearMarker ? false : (lastStepSnapped ?? this.lastStepSnapped),
      destination: destination ?? this.destination,
      path: clearPath ? null : (path ?? this.path),
      isCalculating: isCalculating ?? this.isCalculating,
      isScanning: isScanning ?? this.isScanning,
      isRerouting: isRerouting ?? this.isRerouting,
      error: clearError ? null : (error ?? this.error),
      scanCount: scanCount ?? this.scanCount,
      scanStatus: scanStatus ?? this.scanStatus,
      arrivedAtDestination: (clearPath || clearMarker)
          ? false
          : (arrivedAtDestination ?? this.arrivedAtDestination),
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

  // PDR ⊕ GNN fusion filter. Holds the fused (px,py) and the PDR displacement
  // since the last Wi-Fi fix. Heading is supplied map-aligned by CompassService.
  final FusionEngine _fusion = FusionEngine();

  // ── PDR calibration ──
  // Real floor-plan scale ≈ 7.4 px/m (RoomPixels), NOT 25–50. The old default
  // made every PDR step 3–7× too long → the marker jumped.
  static const double _defaultPixelsPerMeter = MapCalibration.pixelsPerMeter;

  // ── WiFi scanning strategy ──
  // Background scanner requests scans often (GNN only runs on FRESH ones).
  // Floor detection is 100% GNN, so a floor change isn't seen until the next
  // fresh scan — keep these short so floor transitions are picked up quickly.
  static const Duration _backgroundScanInterval = Duration(seconds: 5);
  static const Duration _maxCorrectionAge = Duration(seconds: 90);
  static const int _stepsPerScanTrigger = 15;
  static const Duration _idleScanTrigger = Duration(seconds: 10);

  // (Seed-settle is no longer a fixed timer: the marker is pinned at the (re)seed
  // point until the FIRST CONFIRMED PdrStep, then released — see _onPdrStep. The
  // PDR 3-peak gate guarantees startup jitter never produces a step, so no timer
  // is needed and the first real steps are never dropped.)

  // ── Stairs / floor-transition zone ──
  // Stairs & elevators are where the floor changes, so the moment the marker
  // enters this radius we force an immediate fresh scan AND temporarily scan far
  // more often — both step-triggered and on a short timer (for a standing
  // elevator) — so the new floor is caught quickly. (Uses the typed `landmark`
  // nodes in the walkable graph.)
  static const double _stairsTriggerM = 6.0; // FAST-SCAN radius (NOT the freeze)
  static const int _stairsStepsPerScan = 3;             // أكثف بالمنطقة الانتقالية
  static const Duration _stairsScanInterval =
      Duration(milliseconds: 1200);                     // محاولات أسرع لمسح طازج

  // ── FREEZE = only when actually ENTERING a stairs/elevator (not passing) ──
  // Decoupled from the 6 m fast-scan radius: freeze only when the marker is very
  // close to the transition AND the heading points TOWARD it (wide cone tolerates
  // compass error). Auto-releases if no floor change confirms within the cap.
  static const double _freezeEnterRadiusM = 1.0; // must be ~at the entrance
  static const double _freezeConeDeg = 60; // heading within this of the landmark
  static const int _freezeMaxSteps = 6; // step-cap auto-release
  static const Duration _freezeMaxDuration =
      Duration(seconds: 6); // wall-clock auto-release (fires even if steps stop)

  // ── Stairs/elevator zone scanning ──
  // PDR only DETECTS the zone (nearStairs) to trigger faster FRESH Wi-Fi scans;
  // it does NOT decide the floor. The floor is the fresh GNN's call.

  // ── Junction HOLD tuning (all angles in degrees; distances in metres) ──
  static const double _holdEnterRadiusM = 0.8; // step must land ON the node
  // ENTRY gate (LOOSE ⇒ straight pass-through is real-time, never held): do NOT
  // hold if one branch is clearly the heading's direction. Only hold on genuine
  // ambiguity — a turn not yet taken (lead > clear gate) or two branches within
  // a small angular gap (a real fork).
  static const double _holdEnterClearGate = 30; // lead ≤ this = aligned enough
  static const double _holdEnterSepGate = 20; // AND 2nd at least this beyond lead
  static const double _holdClearGate = 25; // confirm: lead heading-to-branch ≤
  static const double _holdSepGate = 30; // confirm: gap to 2nd branch ≥
  static const int _holdStableSteps = 3; // consecutive clear steps to confirm
  static const int _holdMaxSteps = 8; // safety release after this many steps
  static const Duration _holdMaxDuration = Duration(seconds: 6); // or this long
  static const double _holdBackExcludeDeg = 60; // back-branch exclusion cone
  static const double _catchUpInstantM = 1.5; // ≤ this bank ⇒ single glide
  static const double _catchUpCapM = 1.2; // else drain ≤ this per step

  // ── Floor-change confirmation (anti-flicker) ── In a stairwell the GNN floor
  // reading is ambiguous (mixed RF of both floors) and flickers; committing every
  // reading jumps the marker between floors. Commit a floor change only after N
  // consecutive agreeing readings, OR one very-high-confidence reading.
  static const int _floorConfirmCount = 2; // consecutive agreeing GNN readings
  static const double _floorConfirmConf = 0.92; // or one reading ≥ this confidence

  // ── Off-route detection ──
  // GNN-confirmed: perpendicular distance from path > 2.5 m confirmed twice.
  static const double _offRouteThresholdM = 2.5;
  static const int _offRouteConfirmations = 2;
  // PDR-drift: route is guidance only, so reroute only after the live (fused)
  // position has stayed well off-route for several consecutive steps.
  static const double _pdrRerouteThresholdM = 4.0;
  static const int _pdrRerouteConfirmSteps = 6;

  // ── Map constraint = LIGHT SAFETY ONLY (does not touch the drawn route) ──
  // The marker moves freely by the heading; it is pulled back ONLY if it drifts
  // GROSSLY off every walkable edge (deep inside a wall block), and then only
  // the excess beyond this radius is removed — never a tight centreline snap, so
  // heading-driven movement is never blocked. The destination room is exempt so
  // the marker can step inside on arrival.
  static const double _safetyMaxOffGraphM = 3.5;
  static const double _doorExemptM = 4.0;
  // Arrival: the marker rails on corridors only (never onto the door stub), so
  // it stops at the corridor node nearest the destination door — typically
  // ~1–2 m from the door anchor. Within this radius ⇒ "you have arrived".
  static const double _arrivalM = 3.0;

  // ── Path tracking ──
  // Average px/m for the current floor (used for radii/off-route distance).
  double _pixelsPerMeter = _defaultPixelsPerMeter;
  // Per-axis px/m for the current floor: a PDR step uses the axis of the edge it
  // is on (horizontal edge → X, vertical → Y) so the marker distance matches the
  // anisotropic map and the marker neither gets ahead nor lags by axis.
  double _pxPerMX = _defaultPixelsPerMeter;
  double _pxPerMY = _defaultPixelsPerMeter;

  // ── WiFi + PDR coordination ──
  int _stepsSinceLastScan = 0;
  DateTime? _lastWifiCorrectionAt;
  DateTime? _lastStepAt;
  int _consecutiveOffRouteCount = 0;
  int _pdrOffRouteSteps = 0;
  int _pdrAppliedStepCount = 0; // steps that actually moved the marker
  String? _pendingRerouteZone; // graph room nearest to current pos, for reroute
  bool _rerouteInFlight = false;
  bool _scanInFlight = false;
  bool _wasNearStairs = false; // edge-trigger for the stairs-entry fresh scan
  bool _frozenInZone = false; // marker pinned at a stairs/elevator transition pt
  bool _zoneIsElevator = false; // the frozen zone is an elevator (no GNN zone)
  Timer? _freezeTimer; // wall-clock auto-release if no floor change confirms
  int _freezeSteps = 0; // PDR steps elapsed while frozen (step-cap auto-release)
  bool _wasInFreezeZone = false; // marker was within the freeze radius last step
      // (rising-edge guard: re-freeze only after physically leaving + re-entering)
  int? _pendingFloor; // candidate new floor awaiting confirmation (anti-flicker)
  int _pendingFloorCount = 0; // consecutive GNN readings agreeing on _pendingFloor
  bool _graphSnap = true; // RAIL mode: constrain movement to the nav-graph edges

  // ── Junction HOLD ── pin the marker at an intersection until the branch is
  // confirmed, banking real PDR steps so they are never lost, then replay the
  // banked distance along the confirmed branch (smooth, capped catch-up).
  bool _holdingAtJunction = false; // marker pinned at a junction, awaiting branch
  int? _holdNodeIndex; // graph node index of the held junction
  double _holdNodeX = 0, _holdNodeY = 0; // exact pixel pos of the held node
  int _holdFloor = 0; // floor the held node lives on
  double _holdBackBearingDeg = 0; // bearing node→arrival side (excluded branch)
  double _pendingPx = 0; // banked PDR distance (px) awaiting release
  int? _holdLeadIndex; // neighbour idx of the current leading candidate branch
  int _holdStableCount = 0; // consecutive steps the SAME lead branch stayed clear
  int _holdSteps = 0; // PDR steps since the hold began (safety-release counter)
  DateTime? _holdStartedAt; // hold start (wall-clock timeout safety release)
  Timer? _holdTimer; // wall-clock safety release (fires even if steps STOP)
  double? _holdLastHeading; // last heading seen while held (for timeout release)
  double _releaseDrainPx = 0; // banked distance still draining AFTER release

  Timer? _backgroundScanTimer;
  Timer? _idleCheckTimer;
  Timer? _headingTimer; // pumps the live map-heading so the arrow rotates
  Timer? _stairsScanTimer; // temporary faster Wi-Fi scans near stairs/elevator

  NavigationNotifier(this._api, this._wifi) : super(NavigationState()) {
    // Load the saved map-north calibration eagerly so live navigation uses the
    // user's Test-10 heading from the very first fix (shared, static).
    unawaited(_compass.loadPersistedOffset());
  }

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

  // Re-reads the persisted map-north offset (Test 10) so a calibration done
  // mid-session takes effect immediately on the live arrow + PDR heading.
  Future<void> reloadHeadingCalibration() async {
    await _compass.loadPersistedOffset();
    state = state.copyWith(
      headingCalibrated: _compass.headingCalibrated,
      headingOffsetDeg: _compass.headingOffsetDeg,
    );
  }

  /// Heading-offset calibration: assume the user stands in the nearest straight
  /// corridor FACING along it. Read that corridor's bearing from the walkable
  /// graph and set the fine-tune offset so the CORRECTED heading equals it.
  /// Returns the corridor bearing aligned to (deg), or null if not near a
  /// corridor / no heading fix yet.
  Future<double?> calibrateHeadingToCorridor() async {
    if (!_compass.hasFix) return null;
    final px = _fusion.px, py = _fusion.py;
    if (px == null || py == null) return null;
    await WalkableGraph.instance.ensureLoaded();
    final bearing = WalkableGraph.instance.nearestCorridorBearing(
        px, py, _fusion.floor, _compass.correctedHeadingDeg,
        maxDistPx: 5.0 * _pixelsPerMeter);
    if (bearing == null) return null;
    await _compass.calibrateOffsetForTarget(bearing);
    state = state.copyWith(
      headingOffsetDeg: _compass.headingOffsetDeg,
      liveHeadingDeg: _compass.correctedHeadingDeg,
      mapHeadingDeg: _compass.mapHeadingDeg,
      headingCalibrated: _compass.headingCalibrated,
    );
    return bearing;
  }

  /// Clears the fine-tune heading offset (back to the raw map heading).
  Future<void> clearHeadingOffset() async {
    await _compass.clearHeadingOffset();
    state = state.copyWith(
      headingOffsetDeg: _compass.headingOffsetDeg,
      liveHeadingDeg: _compass.correctedHeadingDeg,
    );
  }

  /// Toggle RAIL mode (graph-constrained movement) vs free dead-reckoning.
  void setGraphSnap(bool value) {
    _graphSnap = value;
    state = state.copyWith(graphSnap: value);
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

    // Load the persisted map-north offset (Test 10) so PDR heading is map-aligned.
    await _compass.loadPersistedOffset();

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

      // A — INITIAL LOCALIZATION: seed the fused position at the predicted
      // room's door anchor and START PDR + compass right away, so the marker
      // tracks the user's movement even before a destination/route exists.
      final anchor = _seedAnchorFor(result);
      if (anchor != null) {
        _seedFusion(anchor.$1, anchor.$2, result.floor);
        _startSensors();
      }

      state = state.copyWith(
        liveX: result.x,
        liveY: result.y,
        liveFloor: result.floor,
        liveZone: result.location,
        liveConfidence: result.confidence,
        liveSmoothed: result.smoothed,
        // With a destination, calculatePath() below seeds the marker at the
        // route SOURCE — don't flash it at the noisy localize pixel first.
        markerPx: state.destination != null ? null : _fusion.px,
        markerPy: state.destination != null ? null : _fusion.py,
        lastCorrectionSource: CorrectionSource.wifiFresh,
        lastScanFresh: true,
        distSinceFixPx: 0,
        headingCalibrated: _compass.headingCalibrated,
        scanCount: 1,
        scanStatus:
            '✓ ${result.location} (${(result.confidence * 100).toInt()}%)',
        clearError: true,
      );
      _lastWifiCorrectionAt = DateTime.now();
      _stepsSinceLastScan = 0;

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

  // Forced location refresh: gets a genuinely fresh Wi-Fi fix now, re-anchors
  // the marker there, and resumes continuous PDR + background tracking.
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

    // Load the persisted map-north offset so PDR heading is map-aligned.
    await _compass.loadPersistedOffset();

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

      // Seat the marker on the predicted room's measured door anchor, restart
      // the fusion filter there, and (re)start PDR + compass so movement
      // tracking resumes from the refreshed position.
      final anchor = _seedAnchorFor(result);
      if (anchor != null) {
        _seedFusion(anchor.$1, anchor.$2, result.floor);
        _startSensors();
      }

      state = state.copyWith(
        liveX: result.x,
        liveY: result.y,
        liveFloor: result.floor,
        liveZone: result.location,
        liveConfidence: result.confidence,
        liveSmoothed: result.smoothed,
        markerPx: _fusion.px,
        markerPy: _fusion.py,
        lastCorrectionSource: CorrectionSource.wifiFresh,
        lastScanFresh: isFresh,
        distSinceFixPx: 0,
        headingCalibrated: _compass.headingCalibrated,
        scanCount: 1,
        scanStatus: isFresh
            ? '✓ ${result.location} (${(result.confidence * 100).toInt()}%)'
            : '⚠ Cached Wi-Fi (Android throttled) — ${result.location}',
        clearError: true,
      );
      _lastWifiCorrectionAt = DateTime.now();
      _stepsSinceLastScan = 0;

      // Resume continuous background correction + idle checks.
      _startBackgroundScanner();
      _startIdleChecker();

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
    _headingTimer?.cancel();
    _headingTimer = null;
    _stairsScanTimer?.cancel();
    _stairsScanTimer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    _freezeTimer?.cancel();
    _freezeTimer = null;
  }

  // Temporary faster Wi-Fi scans while the marker is inside a stairs/elevator
  // zone, so a FLOOR CHANGE is detected quickly even when the user is standing
  // (e.g. in an elevator) and no PDR steps fire. Started on entering the zone,
  // stopped on leaving. (Real fresh-scan rate is still bounded by the OS Wi-Fi
  // scan throttle; the freshness gate runs the GNN only on genuinely new scans.)
  void _startStairsFastScan() {
    _stairsScanTimer?.cancel();
    _stairsScanTimer = Timer.periodic(_stairsScanInterval, (_) {
      if (state.mode != NavigationMode.live || !_wasNearStairs) {
        _stopStairsFastScan();
        return;
      }
      if (!_scanInFlight) _tryWifiCorrection();
    });
  }

  void _stopStairsFastScan() {
    _stairsScanTimer?.cancel();
    _stairsScanTimer = null;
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
        debugPrint('[Floor] decision=CACHED → IGNORED '
            '(no floor change from a cached scan; waiting for a fresh GNN)');
        // Mark the scan stale for the overlay; the marker keeps moving on PDR.
        state = state.copyWith(lastScanFresh: false);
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

  // ─── CORRECTION STEP: GNN is used ONLY for (1) the initial source fix and
  // (2) floor transitions. On an established SAME-FLOOR fix the marker is owned
  // by PDR + map-matching and is NOT moved by the GNN. ───
  void _applyGnnResult(LocalizationResult result) {
    final isFirstFix = !_fusion.hasFix; // the very first fix = initial source
    final previousFloor = _fusion.hasFix ? _fusion.floor : state.liveFloor;
    final prevPx = _fusion.px, prevPy = _fusion.py;
    final prevDistSinceAnchor = _fusion.distSinceAnchor; // for hold/drain accounting
    final wasFrozen = _frozenInZone; // marker pinned in a stairs/elevator zone
    final wasHolding = _holdingAtJunction || _releaseDrainPx > 0.5;

    // ── CONSERVATIVE FLOOR CONFIRMATION (anti-flicker) ──
    // In a stairwell the GNN floor reading is ambiguous (the RF fingerprint is a
    // mix of both floors) and flickers F_a→F_b→F_a. If we committed every reading
    // the marker would jump between floors. So a floor change is acted on ONLY
    // after N consecutive readings agree on the SAME new floor, or one reading is
    // very confident. Until then the reading is IGNORED and the marker stays on
    // the current floor (and stays FROZEN at the transition point if in a zone).
    if (!isFirstFix && previousFloor != null && result.floor != previousFloor) {
      if (_pendingFloor == result.floor) {
        _pendingFloorCount++;
      } else {
        _pendingFloor = result.floor;
        _pendingFloorCount = 1;
      }
      final confirmed = result.confidence >= _floorConfirmConf ||
          _pendingFloorCount >= _floorConfirmCount;
      if (!confirmed) {
        if (kDebugMode) {
          debugPrint('[Floor] candidate F${result.floor} '
              '(pending $_pendingFloorCount/$_floorConfirmCount, '
              'conf ${(result.confidence * 100).toStringAsFixed(0)}%) '
              '— IGNORED, staying F$previousFloor');
        }
        // Ignore this (probably spurious) reading entirely — do NOT touch the
        // marker, the fusion floor, or the freeze. Just record that we scanned.
        _stepsSinceLastScan = 0;
        state = state.copyWith(scanCount: state.scanCount + 1);
        return;
      }
      _pendingFloor = null; // confirmed → act on the change below
      _pendingFloorCount = 0;
    } else {
      _pendingFloor = null; // GNN agrees with the current floor → drop any pending
      _pendingFloorCount = 0;
    }

    // Resolve GNN candidates → door anchors, then let the fusion engine choose
    // the room most consistent with where PDR says we are.
    final candidates = _buildCandidates(result);
    final gnnPixel =
        MapCalibration.meterToPixel(result.x, result.y, result.floor);

    // Does the FRESH GNN still localize us inside a stairs/elevator zone? Used
    // to decide the freeze OUTCOME (geometry-based, robust to the GNN zone
    // string): the GNN pixel is within the trigger radius of a landmark.
    final gZoneLm = WalkableGraph.instance
        .nearestLandmark(gnnPixel.$1, gnnPixel.$2, result.floor);
    final gnnInZone =
        gZoneLm != null && gZoneLm.distPx <= _stairsTriggerM * _pixelsPerMeter;

    // Soft priors (LOW weight; PDR position is the main signal):
    //  • distance to the route corridor (only when a route exists),
    //  • direction toward the destination door.
    final path = state.path;
    final hasRoute = path != null && path.path.isNotEmpty;
    double Function(double, double)? routePerp;
    if (hasRoute) {
      routePerp = (x, y) =>
          _projectPointToPathDistance(x, y, result.floor)?.distancePx ?? 0.0;
    }
    final destAnchor = _destAnchorOnFloor(result.floor);

    final fused = _fusion.onGnnFix(
      candidates: candidates,
      gnnFloor: result.floor,
      confidence: result.confidence,
      gnnPx: gnnPixel.$1,
      gnnPy: gnnPixel.$2,
      use2d: _compass.headingCalibrated,
      routePerpPx: routePerp,
      destPx: destAnchor?.$1,
      destPy: destAnchor?.$2,
    );

    // Keep the per-floor pixel scale in sync if the GNN moved us to a new floor.
    if (result.floor != previousFloor) _applyFloorScale(result.floor);

    // ── Floor decision = FRESH GNN floor (single source of truth) ──
    // The fresh GNN floor is trusted (≈100% correct); PDR direction is NOT used
    // to pick the floor (it confuses up/down). On a floor change ALWAYS reseat
    // the marker on the MATCHING stairs/elevator transition point of the new
    // floor — NEVER on the GNN room/pixel (that placed the marker at the prayer
    // room on F4). Search ORIGIN = the pre-transition marker (the stairwell /
    // elevator point on the old floor, where the freeze pinned it); stairwells
    // are vertically aligned, so the NEAREST stair/elevator node on the new floor
    // to that point IS the matching one. Pick whichever of the stair-flight node
    // (stairs case) and the landmark node (elevator case) is closer.
    if (previousFloor != null && previousFloor != result.floor) {
      final g = WalkableGraph.instance;
      final fb = MapCalibration.meterToPixel(result.x, result.y, result.floor);
      final sx = prevPx ?? fb.$1, sy = prevPy ?? fb.$2;
      // The freeze KNOWS the transport mode (_zoneIsElevator, set from the
      // landmark the marker was pinned to). Seat on the matching transition KIND
      // — NEVER a prayer room / bathroom (those are also type 'landmark') and
      // NEVER the GNN room. If the mode is unknown (a floor change with no prior
      // freeze) take the nearer transition of either kind.
      ({double x, double y, double distPx})? seg;
      String seatKind;
      if (wasFrozen) {
        seg = g.nearestTransitionPoint(sx, sy, result.floor,
            elevator: _zoneIsElevator);
        seatKind = _zoneIsElevator ? 'matching-elevator' : 'matching-stairs';
        seg ??= g.nearestTransitionPoint(sx, sy, result.floor,
            elevator: !_zoneIsElevator); // defensive: kind absent on new floor
      } else {
        final st =
            g.nearestTransitionPoint(sx, sy, result.floor, elevator: false);
        final el =
            g.nearestTransitionPoint(sx, sy, result.floor, elevator: true);
        seg = (st != null && (el == null || st.distPx <= el.distPx)) ? st : el;
        seatKind = 'nearest-transition';
      }
      if (seg != null) {
        _seedFusion(seg.x, seg.y, result.floor);
      } else {
        // Only if the new floor has NO stairs/elevator node at all (never, in
        // practice — a unit test asserts every floor has both).
        _seedFusion(fb.$1, fb.$2, result.floor);
        seatKind = 'gnn-pixel(last-resort)';
      }
      if (kDebugMode) {
        debugPrint('[Floor] decision=FRESH-GNN  F$previousFloor → F${result.floor}'
            '  conf=${(result.confidence * 100).toStringAsFixed(0)}%  seat=$seatKind');
      }
    } else if (kDebugMode) {
      debugPrint('[Floor] decision=FRESH-GNN  F${result.floor} (same floor, kept)'
          '  conf=${(result.confidence * 100).toStringAsFixed(0)}%');
    }

    // ── FREEZE OUTCOME ──
    // If the marker was frozen in a stairs/elevator zone, the fresh GNN decides
    // the outcome — exactly the two cases requested:
    //   • floor CHANGED  → already reseated on the matching transition segment of
    //     the new floor above → UNFREEZE (outcome: changed floor).
    //   • same floor, GNN now clearly OUTSIDE the zone (>trigger radius from any
    //     landmark) → UNFREEZE (outcome: returned to the same floor). While the
    //     GNN still localizes within the zone (inside the stairs/elevator), the
    //     marker stays FROZEN at the transition point — no stair turns/landings
    //     or elevator internals are shown.
    // NOTE: the model has no dedicated 'Elevator' zone; the geometry-based
    // gnnInZone (within the landmark radius) holds through the whole ride AND the
    // exit corridor, so the elevator only unfreezes once you've clearly walked
    // away or the floor changes — which is the intended behaviour.
    if (wasFrozen) {
      final floorChanged = previousFloor != null && previousFloor != result.floor;
      if (floorChanged || !gnnInZone) {
        _endFreeze();
      }
      if (kDebugMode) {
        debugPrint('[Zone] outcome='
            '${floorChanged ? "CHANGED→F${result.floor}" : (_frozenInZone ? "still-in (frozen)" : "same-floor-returned")}'
            '  ${_zoneIsElevator ? "elevator" : "stairs"}');
      }
    }

    // ── SAME-FLOOR established fix ⇒ GNN does NOT move the marker ──
    // PDR + map-matching (the rail) own same-floor movement. The GNN here only
    // confirms the floor (unchanged) and refreshes the displayed zone label; it
    // must NOT re-ease/jump the marker. (GNN moves the marker only on the very
    // first fix = the source, and on a floor change above.) This removes the
    // periodic "jump on every Wi-Fi fix" while walking on one floor.
    if (!isFirstFix &&
        previousFloor == result.floor &&
        prevPx != null &&
        prevPy != null) {
      _fusion.px = prevPx;
      _fusion.py = prevPy;
      // While a junction hold/drain is in progress the bank (_pendingPx /
      // _releaseDrainPx) is unapplied PDR distance that WAS already credited to
      // distSinceAnchor. onGnnFix just zeroed the anchor; restore it so the bank
      // stays accounted (else the eventual release moves the marker in position
      // but the distance vanishes from the scan-distance / disambiguation count).
      if (wasHolding) _fusion.distSinceAnchor = prevDistSinceAnchor;
    }

    // Keep the marker ON the rail: snap the Wi-Fi-corrected position onto the
    // nearest walkable edge (RAIL mode) so a GNN fix can never leave the marker
    // floating off the edges / in a room / in the gray margin — exactly like
    // PDR steps already do via advanceAlongGraph. SKIP while frozen: the marker
    // is already pinned exactly on a stairs/elevator transition node and the
    // generic rail-snap could pull it onto a nearby corridor edge. Likewise skip
    // while holding at a junction — the marker is pinned exactly on the node.
    if (!wasFrozen && !_holdingAtJunction) {
      _snapMarkerToGraph();
    }

    // The DISPLAYED zone is the fused decision — PDR can override a near-room
    // GNN mistake (e.g. show 306 when the GNN said 304).
    final shownZone = fused.zone.isNotEmpty ? fused.zone : result.location;
    final offRouteM = _liveOffRouteMeters();

    state = state.copyWith(
      liveX: result.x,
      liveY: result.y,
      liveFloor: result.floor,
      liveZone: shownZone,
      liveConfidence: result.confidence,
      liveSmoothed: result.smoothed,
      markerPx: _fusion.px,
      markerPy: _fusion.py,
      lastCorrectionSource: CorrectionSource.wifiFresh,
      lastScanFresh: true,
      distSinceFixPx: 0,
      offRouteDistanceM: offRouteM,
      headingCalibrated: _compass.headingCalibrated,
      scanCount: state.scanCount + 1,
      scanStatus: fused.overrodeGnn
          ? '✓ $shownZone  (PDR over ${result.location})'
          : '✓ $shownZone (${(result.confidence * 100).toInt()}%)',
      clearError: true,
    );
    _lastWifiCorrectionAt = DateTime.now();
    _stepsSinceLastScan = 0;
    _pdrOffRouteSteps = 0;

    if (!hasRoute) return;

    // Floor change → reroute.
    if (previousFloor != null &&
        previousFloor != result.floor &&
        result.confidence >= 0.65) {
      debugPrint(
          '[Nav] Floor change $previousFloor→${result.floor} — rerouting');
      _scheduleReroute();
      return;
    }

    // Off-route detection from the FUSED position (not the raw GNN point).
    if (offRouteM != null) {
      if (offRouteM > _offRouteThresholdM && result.confidence >= 0.65) {
        _consecutiveOffRouteCount++;
        debugPrint('[Nav] Off-route #$_consecutiveOffRouteCount: '
            '${offRouteM.toStringAsFixed(1)} m from path');
        if (_consecutiveOffRouteCount >= _offRouteConfirmations) {
          _consecutiveOffRouteCount = 0;
          _scheduleReroute();
        }
      } else {
        _consecutiveOffRouteCount = 0;
      }
    }
  }

  // ── Recalculate the route from the CURRENT fused position/zone. The route is
  // guidance, not a constraint, so we always reroute from where the user is. ──
  void _scheduleReroute() {
    if (_rerouteInFlight) return;
    _rerouteInFlight = true;
    // Reroute from the walkable-graph room nearest the CURRENT fused position
    // (more accurate than the stale GNN zone after the user has walked).
    if (_fusion.px != null && _fusion.py != null) {
      _pendingRerouteZone = WalkableGraph.instance
          .nearestRoomLabel(_fusion.px!, _fusion.py!, _fusion.floor);
    }
    state = state.copyWith(
      isRerouting: true,
      scanStatus: 'Off route — recalculating...',
    );
    calculatePath().whenComplete(() {
      _rerouteInFlight = false;
      _pendingRerouteZone = null;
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

    // Source zone: a reroute uses the graph room nearest the current position;
    // otherwise the manual room / live fused zone.
    String? sourceZone = _pendingRerouteZone;
    if (sourceZone == null) {
      if (state.mode == NavigationMode.manual && state.userLocation != null) {
        final rn = state.userLocation!.roomNumber;
        if (rn != null) sourceZone = 'Room$rn';
      } else if (state.mode == NavigationMode.live && state.liveZone != null) {
        sourceZone = state.liveZone;
      }
    }
    final destRn = state.destination!.roomNumber;
    final destZone = destRn != null ? 'Room$destRn' : null;

    final tracking = _fusion.hasFix; // already localized & walking?
    _consecutiveOffRouteCount = 0;
    _pdrOffRouteSteps = 0;
    _stepsSinceLastScan = 0;

    // Seed the marker at the SOURCE up-front (before the async route call), so
    // the user marker is never momentarily shown at the destination while the
    // path computes. Only when we are not already tracking a live position.
    if (!tracking) {
      _pdrAppliedStepCount = 0;
      final srcAnchor = RoomAnchors.resolve(sourceZone, uf);
      if (srcAnchor != null) _seedFusion(srcAnchor.$1, srcAnchor.$2, uf);
    }
    final seeded = _fusion.hasFix;

    state = state.copyWith(
      isCalculating: true,
      clearError: true,
      clearPath: true,
      clearMarker: !tracking && !seeded,
      markerPx: (!tracking && seeded) ? _fusion.px : null,
      markerPy: (!tracking && seeded) ? _fusion.py : null,
      pdrSteps: !tracking ? 0 : null,
      pdrAppliedSteps: !tracking ? 0 : null,
      distSinceFixPx: !tracking ? 0 : null,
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
        _applyFloorScale(uf);

        // Pin the marker EXACTLY at the route's SOURCE node so it coincides with
        // the start of the drawn route (the orange route-start dot). Manual with
        // a resolvable room keeps its precise door seed; live (often a corridor
        // whose GNN pixel is noisy) snaps to the route source. Never on a reroute
        // or after the user has already walked.
        final snapToSource = !_fusion.hasFix ||
            (state.mode == NavigationMode.live &&
                _pendingRerouteZone == null &&
                _pdrAppliedStepCount == 0);
        if (snapToSource) {
          final sp = path.path.first;
          _seedFusion(sp.x, sp.y, sp.floor);
        }

        state = state.copyWith(
          path: path,
          isCalculating: false,
          markerPx: _fusion.px,
          markerPy: _fusion.py,
          offRouteDistanceM: _liveOffRouteMeters(),
        );

        _lastWifiCorrectionAt = DateTime.now();
        _startSensors(); // idempotent: compass + PDR + heading ticker
      } else {
        state = state.copyWith(
          path: path,
          isCalculating: false,
          error:
              path.success ? null : (path.error ?? 'Failed to calculate path'),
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
    final now = DateTime.now();
    _lastStepAt = now;

    // ── No startup pin/timer ── A PdrStep is emitted ONLY after the PDR's 3-peak
    // confirmation gate (real, rhythmic walking) — startup accelerometer jitter
    // never produces a step, so the marker is naturally pinned at the (re)seed
    // point until walking is CONFIRMED. The PDR backfills the first steps it
    // withheld during confirmation; we apply them here so the marker catches up
    // to the real position (several rapid calls → one eased AnimatedPositioned
    // glide = a SMOOTH catch-up), then moves in real time every step.
    _stepsSinceLastScan++;

    // ── PREDICTION STEP ──
    // Move the marker by (step length × pixels-per-metre) in the ARROW/heading
    // direction — exactly the way the arrow points:
    //   step_px = stepMeters × pxPerMetre
    //   Δpx = +step_px·sin(heading) ,  Δpy = −step_px·cos(heading)
    // (per-axis, inside FusionEngine.onStep). Map geometry is ONLY a light
    // safety net below — it never drives or redirects the motion.
    final heading = _compass.hasFix ? _compass.correctedHeadingDeg : null;
    final preX = _fusion.px, preY = _fusion.py;

    // ── MOVEMENT ──
    // RAIL mode (graph-constrained): PDR distance advances the marker ALONG the
    // navigation-graph edges; the heading only chooses direction + which edge to
    // take at a junction. The marker can never leave a walkable edge (no walls)
    // and a noisy compass can't drag it off-corridor. Falls back to free
    // dead-reckoning if RAIL is off or the floor has no graph.
    // ── FREEZE in the stairs/elevator zone ──
    // While inside a floor-transition zone the marker is pinned at the transition
    // point: PDR must NOT walk it through stair turns/landings or elevator
    // internals. The next fresh GNN (in _applyGnnResult) decides the outcome
    // (same floor / new floor) and unfreezes. PDR still counts steps (totalSteps)
    // but does not translate the marker.
    // FREEZE auto-release by STEP CAP (the timer covers the no-steps case): if
    // we have been frozen for too many steps with no confirmed floor change, it
    // was a false freeze (or a return) → unfreeze and resume same-floor movement
    // THIS step.
    if (_frozenInZone) {
      _freezeSteps++;
      if (_freezeSteps >= _freezeMaxSteps) {
        if (kDebugMode) {
          debugPrint('[Zone] AUTO-RELEASE after $_freezeSteps steps '
              '(no floor change) — resume same floor');
        }
        _endFreeze();
      }
    }

    var movedOnGraph = false;
    if (!_frozenInZone &&
        _graphSnap &&
        heading != null &&
        preX != null &&
        preY != null) {
      final g = WalkableGraph.instance;
      // Per-axis distance: use the orientation of the edge the marker is on so a
      // horizontal step uses X px/m and a vertical step uses Y px/m (the map is
      // anisotropic); diagonal/unknown falls back to the scalar average.
      final axis = g.edgeAxisAt(preX, preY, _fusion.floor);
      final pxPerM = axis == CorridorAxis.horizontal
          ? _pxPerMX
          : axis == CorridorAxis.vertical
              ? _pxPerMY
              : _pixelsPerMeter;
      final stepPx = step.stepLengthMeters * pxPerM;

      if (_holdingAtJunction) {
        // ── (A) HELD at a junction ── bank this real step (never lost) and keep
        // the marker pinned EXACTLY on the node; the user really walked, so
        // credit distSinceAnchor (Wi-Fi scan-distance honesty). Then try to
        // confirm the branch and release. NOTE: use the SCALAR px/m for the bank —
        // the marker is pinned ON the junction node, where edgeAxisAt is ambiguous
        // (incident edges of different axes tie), so the per-axis value would be
        // arbitrary. The confirmed branch's true axis is unknown until release.
        final bankPx = step.stepLengthMeters * _pixelsPerMeter;
        _pendingPx += bankPx;
        _fusion.distSinceAnchor += bankPx;
        _holdSteps++;
        _holdLastHeading = heading;
        _fusion.px = _holdNodeX;
        _fusion.py = _holdNodeY;
        movedOnGraph = true;
        _tryConfirmAndRelease(heading, now); // may move + clear/drain
      } else if (_releaseDrainPx > 0.5) {
        // ── (B) DRAINING a confirmed bank ── advance this real step PLUS a
        // capped catch-up slice along the corridor (live heading is now past the
        // junction). Credit only the distance actually travelled, splitting it
        // into the real step (distSinceAnchor) and the catch-up slice (drain) —
        // so a short clamp at a dead-end never silently loses banked pixels.
        final slice = min(_releaseDrainPx, _catchUpCapM * _pixelsPerMeter);
        final np =
            g.advanceAlongGraph(preX, preY, _fusion.floor, heading, stepPx + slice);
        if (np != null) {
          final moved = sqrt(pow(np.x - preX, 2) + pow(np.y - preY, 2));
          _fusion.px = np.x;
          _fusion.py = np.y;
          _fusion.distSinceAnchor += min(stepPx, moved);
          _releaseDrainPx -= max(0.0, moved - stepPx); // only the drained part
          if (_releaseDrainPx <= 0.5) _releaseDrainPx = 0;
          movedOnGraph = true;
        }
      } else {
        // ── (C) NORMAL rail move ── then test for junction-hold ENTRY on the
        // prospective post-step position (one advanceAlongGraph call, reused).
        final np = g.advanceAlongGraph(preX, preY, _fusion.floor, heading, stepPx);
        if (np != null) {
          if (_maybeEnterJunctionHold(np.x, np.y, preX, preY, heading, stepPx, now)) {
            movedOnGraph = true; // entered hold: marker pinned, this step banked
          } else {
            _fusion.px = np.x;
            _fusion.py = np.y;
            _fusion.distSinceAnchor +=
                sqrt(pow(np.x - preX, 2) + pow(np.y - preY, 2));
            movedOnGraph = true;
          }
        }
      }
    }
    if (!_frozenInZone && !movedOnGraph) {
      _fusion.onStep(stepMeters: step.stepLengthMeters, mapHeadingDeg: heading);
    }

    // Position AFTER the PDR step but BEFORE the wall constraint (diagnostic).
    final postStepX = _fusion.px, postStepY = _fusion.py;
    final wallSnapped = _applyMapConstraints();

    // NOTE: floor transition is NOT decided here from PDR/stair direction (that
    // confused up vs down). PDR only moves the marker + flags the stairs zone
    // (nearStairs below ⇒ faster fresh scans). The FLOOR is decided solely by the
    // fresh GNN in _applyGnnResult (≈100% correct), never from cached scans.

    final appliedPx = (preX != null && preY != null && _fusion.px != null)
        ? sqrt(pow(_fusion.px! - preX, 2) + pow(_fusion.py! - preY, 2))
        : 0.0;
    if (appliedPx > 0.1) _pdrAppliedStepCount++;

    // ── Corridor/graph classification — DIAGNOSTIC ONLY (movement always
    // follows the heading above; this only feeds the on-map overlay). ──
    final ctx = (_fusion.px != null && _fusion.py != null)
        ? WalkableGraph.instance
            .corridorContext(_fusion.px!, _fusion.py!, _fusion.floor, _pixelsPerMeter)
        : null;
    final loc = ctx == null
        ? LocationContext.open
        : ctx.nearLandmark
            ? LocationContext.stairs
            : ctx.nearJunction
                ? LocationContext.junction
                : ctx.axis == CorridorAxis.horizontal
                    ? LocationContext.hCorridor
                    : ctx.axis == CorridorAxis.vertical
                        ? LocationContext.vCorridor
                        : LocationContext.open;
    final inCorridor = ctx != null &&
        ctx.axis != CorridorAxis.none &&
        !ctx.nearJunction &&
        !ctx.nearLandmark;
    final intendedPx = step.stepLengthMeters * _pixelsPerMeter;
    final stuck =
        wallSnapped && intendedPx > 0.5 && appliedPx < 0.3 * intendedPx;

    // ── FAST-SCAN zone (6 m): being NEAR a stairs/elevator only makes us scan
    // Wi-Fi faster so a real floor change is caught quickly. It does NOT freeze
    // the marker. (Decoupled from the freeze radius below.) ──
    final lm = (_fusion.px != null && _fusion.py != null)
        ? WalkableGraph.instance
            .nearestLandmark(_fusion.px!, _fusion.py!, _fusion.floor)
        : null;
    final nearStairs =
        lm != null && lm.distPx <= _stairsTriggerM * _pixelsPerMeter;
    if (nearStairs && !_wasNearStairs) {
      _stepsSinceLastScan = 0;
      _startStairsFastScan();
      if (!_scanInFlight) unawaited(_tryWifiCorrection());
    } else if (!nearStairs && _wasNearStairs) {
      _stopStairsFastScan();
    }
    _wasNearStairs = nearStairs;

    // ── FREEZE only when actually ENTERING a stairs/elevator (≤ ~1 m AND heading
    // pointing TOWARD it), NOT merely passing beside it. Walking a normal
    // corridor never freezes (heading is along the corridor, not into the well).
    // The wide cone tolerates compass error. The freeze fires ONLY on the rising
    // edge (was OUTSIDE the freeze radius, now inside) — so after an auto-release
    // the marker must physically LEAVE and re-enter before it can freeze again
    // (prevents an immediate re-freeze loop that would keep it stuck). ──
    final mx0 = _fusion.px, my0 = _fusion.py;
    var inFreezeZone = false;
    ({double x, double y, double distPx})? tp;
    var isElev = false;
    if (mx0 != null && my0 != null) {
      final g = WalkableGraph.instance;
      final freezeRadPx = _freezeEnterRadiusM * _pixelsPerMeter;
      final stTP = g.nearestTransitionPoint(mx0, my0, _fusion.floor, elevator: false);
      final elTP = g.nearestTransitionPoint(mx0, my0, _fusion.floor, elevator: true);
      if (stTP != null && stTP.distPx <= freezeRadPx) {
        tp = stTP;
        isElev = false;
      }
      if (elTP != null &&
          elTP.distPx <= freezeRadPx &&
          (tp == null || elTP.distPx < tp.distPx)) {
        tp = elTP;
        isElev = true;
      }
      inFreezeZone = tp != null;
    }
    if (!_frozenInZone &&
        inFreezeZone &&
        !_wasInFreezeZone && // rising edge only (just walked INTO the zone)
        heading != null &&
        tp != null &&
        mx0 != null &&
        my0 != null) {
      // Heading toward the landmark? (bearing marker→landmark vs heading.) If the
      // marker is essentially ON the node the bearing is ill-defined → treat as
      // entering (you are at the entrance).
      final entering = tp.distPx < 1.0
          ? true
          : _angDiffDeg(
                  (atan2(tp.x - mx0, -(tp.y - my0)) * 180.0 / pi % 360 + 360) % 360,
                  heading) <=
              _freezeConeDeg;
      if (entering) {
        _clearJunctionHold();
        _pendingPx = 0;
        _releaseDrainPx = 0;
        _frozenInZone = true;
        _zoneIsElevator = isElev;
        _fusion.px = tp.x;
        _fusion.py = tp.y;
        _freezeSteps = 0;
        _freezeTimer?.cancel();
        _freezeTimer = Timer(_freezeMaxDuration, _onFreezeTimeout);
        if (kDebugMode) {
          debugPrint('[Zone] ENTER ${isElev ? "elevator" : "stairs"} '
              '(≤${_freezeEnterRadiusM}m + heading toward) → FROZEN');
        }
      }
    }
    _wasInFreezeZone = inFreezeZone;

    if (kDebugMode) {
      debugPrint('[PDR] raw=${_compass.headingDeg.toStringAsFixed(0)} '
          'move/arrow=${heading?.toStringAsFixed(0)} ctx=${loc.name} '
          'post=(${_fusion.px?.toStringAsFixed(0)},${_fusion.py?.toStringAsFixed(0)}) '
          'wall=${wallSnapped ? "safety" : "-"} stuck=$stuck '
          'stairs=$nearStairs Δ=${appliedPx.toStringAsFixed(1)}px');
    }

    // ── Arrival: the marker rails on corridors only (door stubs are excluded
    // from the rail), so it naturally stops at the corridor node nearest the
    // destination door. When it gets within _arrivalM of the door anchor on the
    // destination floor, latch "arrived". The route polyline still reaches the
    // door — only the marker stops short, on the corridor. ──
    var arrived = state.arrivedAtDestination;
    final dest = state.destination;
    if (dest != null && _fusion.px != null && _fusion.py != null) {
      final destA = _destAnchorOnFloor(_fusion.floor);
      if (destA != null) {
        final dM = sqrt(pow(_fusion.px! - destA.$1, 2) +
                pow(_fusion.py! - destA.$2, 2)) /
            _pixelsPerMeter;
        if (dM <= _arrivalM) arrived = true;
      }
    }

    final offRouteM = _liveOffRouteMeters();
    state = state.copyWith(
      markerPx: _fusion.px,
      markerPy: _fusion.py,
      arrivedAtDestination: arrived,
      pdrSteps: step.totalSteps,
      pdrAppliedSteps: _pdrAppliedStepCount,
      lastStepAppliedPx: appliedPx,
      lastStepSnapped: wallSnapped,
      liveHeadingDeg: heading, // corrected heading (map + offset) — drives arrow
      movementHeadingDeg: heading,
      mapHeadingDeg: _compass.hasFix ? _compass.mapHeadingDeg : null,
      headingOffsetDeg: _compass.headingOffsetDeg,
      rawMagneticDeg: _compass.hasFix ? _compass.headingDeg : null,
      headingUsingTable: _compass.usingTable,
      headingUsingLinearFit: _compass.usingLinearFit,
      headingCalibrated: _compass.headingCalibrated,
      prePx: postStepX,
      prePy: postStepY,
      locationContext: loc,
      corridorDistPx: (ctx != null && ctx.distPx.isFinite) ? ctx.distPx : null,
      corridorAssistWouldApply: inCorridor,
      markerStuckAtWall: stuck,
      markerRecovering: false,
      nearStairs: nearStairs,
      lastCorrectionSource: CorrectionSource.pdr,
      distSinceFixPx: _fusion.distSinceAnchor,
      offRouteDistanceM: offRouteM,
    );

    // PDR-drift reroute: the route is guidance, but if the live position drifts
    // well off it for several consecutive steps, recalculate from here.
    if (offRouteM != null && state.path != null && !_rerouteInFlight) {
      if (offRouteM > _pdrRerouteThresholdM) {
        _pdrOffRouteSteps++;
        if (_pdrOffRouteSteps >= _pdrRerouteConfirmSteps) {
          _pdrOffRouteSteps = 0;
          _scheduleReroute();
        }
      } else {
        _pdrOffRouteSteps = 0;
      }
    }

    // Request a Wi-Fi correction periodically — and MORE often while in a
    // stairs/floor-transition zone so the floor change is caught quickly.
    final stepsTrigger = nearStairs ? _stairsStepsPerScan : _stepsPerScanTrigger;
    if (_stepsSinceLastScan >= stepsTrigger && !_scanInFlight) {
      _stepsSinceLastScan = 0;
      _tryWifiCorrection();
    }
  }

  // Forward direction along a corridor axis from the compass heading: +1/−1 if
  // the heading has a clear along-axis component, else 0 (≈ perpendicular →
  // caller falls back to the last known direction). Image frame: heading vector
  // is (sin, −cos); horizontal axis uses its x-part, vertical its y-part.
  @visibleForTesting
  static double corridorAlongSign(CorridorAxis axis, double? heading) {
    if (axis == CorridorAxis.none || heading == null) return 0;
    final r = heading * pi / 180.0;
    final proj = axis == CorridorAxis.horizontal ? sin(r) : -cos(r);
    return proj.abs() > 0.26 ? (proj >= 0 ? 1.0 : -1.0) : 0.0; // 0.26 ≈ 15°
  }

  // |projection of [heading] onto the corridor [axis]|: 1 = perfectly along the
  // axis, 0 = perpendicular. Lets the caller engage the axis-assist ONLY when
  // the user is really walking ALONG a corridor (high alignment), and stay on
  // the free compass heading when moving across/at an angle in open/wide halls.
  @visibleForTesting
  static double axisAlignment(CorridorAxis axis, double? heading) {
    if (axis == CorridorAxis.none || heading == null) return 0;
    final r = heading * pi / 180.0;
    final along = axis == CorridorAxis.horizontal ? sin(r) : -cos(r);
    return along.abs();
  }

  // Build fusion candidates from the GNN top-5, resolving each zone to its
  // measured door-anchor pixel on the given floor.
  List<AnchorCandidate> _buildCandidates(LocalizationResult r) {
    final list = <AnchorCandidate>[];
    final seen = <String>{};
    // Resolve each room to the door NEAREST the current PDR position, so a
    // multi-door room is entered through the closest valid door.
    final gp = MapCalibration.meterToPixel(r.x, r.y, r.floor);
    final fromX = _fusion.px ?? gp.$1;
    final fromY = _fusion.py ?? gp.$2;
    void add(String zone, double prob) {
      if (zone.isEmpty || seen.contains(zone)) return;
      seen.add(zone);
      final a = RoomAnchors.resolveNearest(zone, r.floor, fromX, fromY);
      list.add(AnchorCandidate(zone, prob, a?.$1, a?.$2));
    }

    if (r.top5.isNotEmpty) {
      for (final c in r.top5) {
        add(c.zone, c.prob);
      }
    } else {
      add(r.location, r.confidence); // fallback when server omitted top5
    }
    return list;
  }

  // ═══════════════════════════════════════════════════
  // Helpers
  // ═══════════════════════════════════════════════════
  void _resetTrackingState() {
    _pixelsPerMeter = _defaultPixelsPerMeter;
    _stepsSinceLastScan = 0;
    _lastWifiCorrectionAt = null;
    _lastStepAt = null;
    _consecutiveOffRouteCount = 0;
    _pdrOffRouteSteps = 0;
    _pdrAppliedStepCount = 0;
    _pendingRerouteZone = null;
    _rerouteInFlight = false;
    _scanInFlight = false;
    _wasNearStairs = false;
    _endFreeze();
    _wasInFreezeZone = false;
    _zoneIsElevator = false;
    _pendingFloor = null;
    _pendingFloorCount = 0;
    _clearJunctionHold();
    _pendingPx = 0;
    _releaseDrainPx = 0;
    _headingTimer?.cancel();
    _headingTimer = null;
    _stairsScanTimer?.cancel();
    _stairsScanTimer = null;
    _compass.stop(); // keeps the persisted map-north offset
  }

  // Sets the fusion engine's per-axis pixel scale + the average (off-route m).
  void _applyFloorScale(int floor) {
    final s = MapCalibration.pxPerMeter(floor);
    _fusion.pixelsPerMeterX = s.$1;
    _fusion.pixelsPerMeterY = s.$2;
    _pxPerMX = s.$1;
    _pxPerMY = s.$2;
    _pixelsPerMeter = 0.5 * (s.$1 + s.$2);
  }

  // Re-seeds the fused position at a known pixel + applies that floor's scale.
  void _seedFusion(double px, double py, int floor) {
    _clearJunctionHold(); // a (re)seed relocates the marker — drop any hold/bank
    _pendingPx = 0;
    _releaseDrainPx = 0;
    _endFreeze(); // a reseed ends any freeze cleanly (flag + timer + steps)
    _applyFloorScale(floor);
    _fusion.reset(startPx: px, startPy: py, startFloor: floor);
    _snapMarkerToGraph(); // keep the (re)seed point on the rail too
    // No pin needed: the marker stays put until the PDR confirms real walking
    // (3-peak gate), then the backfilled first steps catch it up.
  }

  // Snap the fused marker FULLY onto the nearest walkable (non-door) edge when
  // RAIL mode is on, so the marker is ALWAYS on an edge — including right after a
  // Wi-Fi/GNN fix or a (re)seed, not only during PDR steps (which already rail via
  // advanceAlongGraph). No-op if RAIL is off or the floor's graph isn't loaded.
  void _snapMarkerToGraph() {
    if (!_graphSnap) return;
    final px = _fusion.px, py = _fusion.py;
    if (px == null || py == null) return;
    final near = WalkableGraph.instance.nearestRailPoint(px, py, _fusion.floor);
    if (near != null) {
      _fusion.px = near.x;
      _fusion.py = near.y;
    }
  }

  // ── Junction HOLD ─────────────────────────────────────────────────────────
  // Smallest absolute angular difference in degrees (0..180).
  static double _angDiffDeg(double a, double b) {
    var d = (a - b).abs() % 360;
    if (d > 180) d = 360 - d;
    return d;
  }

  // Try to ENTER a hold after a normal rail step landed at (npX,npY). Returns
  // true (and pins the marker on the junction node, banking THIS step) only when
  // the post-step position lands ON an intersection (non-door degree ≥ 3) whose
  // branch is genuinely AMBIGUOUS — i.e. the heading does NOT clearly pick one
  // dominant branch. Walking straight through an obvious junction does NOT hold.
  bool _maybeEnterJunctionHold(double npX, double npY, double preX, double preY,
      double heading, double stepPx, DateTime now) {
    final g = WalkableGraph.instance;
    final jn = g.nearestJunctionNode(
        npX, npY, _fusion.floor, _holdEnterRadiusM * _pixelsPerMeter);
    if (jn == null || jn.degree < 3) return false;

    // Back-branch = the branch pointing back toward where we came from. Ill-
    // defined if we are essentially ON the node → use the full candidate set.
    final fromNodeToPre = sqrt(pow(jn.x - preX, 2) + pow(jn.y - preY, 2));
    double? backBearing;
    if (fromNodeToPre >= 1.0) {
      final backDir = (heading + 180) % 360;
      var best = double.infinity;
      for (final b in g.branchesAt(_fusion.floor, jn.index)) {
        final d = _angDiffDeg(b.bearingDeg, backDir);
        if (d < best) {
          best = d;
          backBearing = b.bearingDeg;
        }
      }
    }

    final cands = g.branchesAt(_fusion.floor, jn.index,
        backBearingDeg: backBearing, backExcludeDeg: _holdBackExcludeDeg);
    if (cands.length < 2) return false; // no real choice (corner / single exit)

    // CLEAR direction ⇒ the user is plainly going one way ⇒ do NOT hold (the
    // marker keeps moving in real time, even through a junction). Gap-based, so a
    // straight pass-through past an angled side-branch never freezes. HOLD only
    // when the heading can't pick a single branch (a turn not yet taken, or two
    // similarly-aligned branches = a genuine fork).
    cands.sort((a, b) => _angDiffDeg(a.bearingDeg, heading)
        .compareTo(_angDiffDeg(b.bearingDeg, heading)));
    final lead = _angDiffDeg(cands[0].bearingDeg, heading);
    final second = _angDiffDeg(cands[1].bearingDeg, heading);
    final clearDirection =
        lead <= _holdEnterClearGate && (second - lead) >= _holdEnterSepGate;
    if (clearDirection) return false;

    // ENTER the hold: pin on the node. The arrival step's travel is ALREADY
    // consumed by snapping the marker onto the node, so the bank starts EMPTY
    // (banking stepPx here would double-apply the arrival step ⇒ overshoot). Only
    // subsequent HELD steps — the user walking PAST the junction — get banked.
    // distSinceAnchor still gets the one real step (Wi-Fi scan-distance honesty).
    _holdingAtJunction = true;
    _holdNodeIndex = jn.index;
    _holdNodeX = jn.x;
    _holdNodeY = jn.y;
    _holdFloor = _fusion.floor;
    _holdBackBearingDeg = backBearing ?? ((heading + 180) % 360);
    _fusion.px = jn.x;
    _fusion.py = jn.y;
    _pendingPx = 0;
    _fusion.distSinceAnchor += stepPx;
    _holdLeadIndex = null;
    _holdStableCount = 0;
    _holdSteps = 1;
    _holdStartedAt = now;
    _holdLastHeading = heading;
    // Wall-clock safety release: fires even if PDR steps STOP or the compass
    // loses its fix (the per-step caps inside _tryConfirmAndRelease cannot).
    _holdTimer?.cancel();
    _holdTimer = Timer(_holdMaxDuration, _onHoldTimeout);
    if (kDebugMode) {
      debugPrint('[Junction] ENTER node#${jn.index} deg=${jn.degree} '
          'cands=${cands.length} lead=${lead.toStringAsFixed(0)}° — PINNED, banking');
    }
    return true;
  }

  // While held: decide whether the branch is confirmed (stable + clearly one
  // branch) or the safety cap is hit, and release accordingly. No-op otherwise.
  void _tryConfirmAndRelease(double heading, DateTime now) {
    final idx = _holdNodeIndex;
    if (idx == null) return;
    final g = WalkableGraph.instance;
    final tooLong = _holdSteps >= _holdMaxSteps ||
        (_holdStartedAt != null &&
            now.difference(_holdStartedAt!) >= _holdMaxDuration);

    final cands = g.branchesAt(_holdFloor, idx,
        backBearingDeg: _holdBackBearingDeg, backExcludeDeg: _holdBackExcludeDeg);
    if (cands.isEmpty) {
      // Degenerate: no forward branch (all within the back cone). Give up the
      // hold rather than replay down the back-branch; keep the marker on the node.
      if (tooLong) _abandonHold();
      return;
    }
    cands.sort((a, b) => _angDiffDeg(a.bearingDeg, heading)
        .compareTo(_angDiffDeg(b.bearingDeg, heading)));
    final leadBr = cands[0];
    final leadAng = _angDiffDeg(leadBr.bearingDeg, heading);
    final secondAng =
        cands.length > 1 ? _angDiffDeg(cands[1].bearingDeg, heading) : 999.0;
    final clearSingle =
        leadAng <= _holdClearGate && (secondAng - leadAng) >= _holdSepGate;

    if (clearSingle) {
      if (_holdLeadIndex == leadBr.toIndex) {
        _holdStableCount++;
      } else {
        _holdLeadIndex = leadBr.toIndex;
        _holdStableCount = 1;
      }
    } else {
      _holdLeadIndex = null;
      _holdStableCount = 0;
    }

    if (clearSingle && _holdStableCount >= _holdStableSteps) {
      if (kDebugMode) {
        debugPrint('[Junction] CONFIRM branch#${leadBr.toIndex} '
            '${leadBr.bearingDeg.toStringAsFixed(0)}° (stable $_holdStableCount) '
            'bank=${_pendingPx.toStringAsFixed(0)}px');
      }
      _releaseAlong(leadBr.toIndex);
      return;
    }
    if (tooLong) {
      if (kDebugMode) {
        debugPrint('[Junction] SAFETY release after $_holdSteps steps along '
            'best branch#${leadBr.toIndex} ${leadBr.bearingDeg.toStringAsFixed(0)}°');
      }
      _releaseAlong(leadBr.toIndex);
    }
  }

  // Wall-clock safety release (fires from the Timer even if PDR steps STOP or the
  // compass loses its fix). Picks the best forward branch by the last-known
  // heading and releases; pushes the new marker position to the UI directly,
  // since this runs OUTSIDE the _onPdrStep state emit.
  void _onHoldTimeout() {
    if (!mounted || !_holdingAtJunction) return;
    final idx = _holdNodeIndex;
    final h = _holdLastHeading ?? ((_holdBackBearingDeg + 180) % 360);
    final cands = idx == null
        ? const <({int toIndex, double bearingDeg})>[]
        : WalkableGraph.instance.branchesAt(_holdFloor, idx,
            backBearingDeg: _holdBackBearingDeg,
            backExcludeDeg: _holdBackExcludeDeg);
    if (cands.isEmpty) {
      _abandonHold(); // no forward branch ⇒ no move, no emit
      return;
    }
    final beforeX = _fusion.px, beforeY = _fusion.py;
    final ranked = cands.toList()
      ..sort((a, b) =>
          _angDiffDeg(a.bearingDeg, h).compareTo(_angDiffDeg(b.bearingDeg, h)));
    if (kDebugMode) {
      debugPrint('[Junction] TIMEOUT release along best branch#'
          '${ranked.first.toIndex} bank=${_pendingPx.toStringAsFixed(0)}px');
    }
    _releaseAlong(ranked.first.toIndex);
    // We are OUTSIDE _onPdrStep, so push a self-consistent frame — but only if
    // the marker actually moved (a 0-bank timeout is a no-op pin).
    if (_fusion.px != beforeX || _fusion.py != beforeY) {
      state = state.copyWith(
        markerPx: _fusion.px,
        markerPy: _fusion.py,
        distSinceFixPx: _fusion.distSinceAnchor,
        lastCorrectionSource: CorrectionSource.pdr,
      );
    }
  }

  // Abandon a hold without moving (degenerate no-forward-branch case): keep the
  // marker on the node, drop the (tiny) bank.
  void _abandonHold() {
    _clearJunctionHold();
    _pendingPx = 0;
    _releaseDrainPx = 0;
  }

  // Release the hold: replay the banked distance down the CONFIRMED branch
  // [toIndex] (seeded by node index, NOT a vertex bearing — advanceAlongGraph is
  // ambiguous started exactly on a junction vertex). Small bank ⇒ a single
  // animated glide; large bank ⇒ one capped slice now + a smooth drain over
  // subsequent steps (never a multi-metre teleport, never a lost pixel).
  void _releaseAlong(int toIndex) {
    final g = WalkableGraph.instance;
    final fromIdx = _holdNodeIndex;
    final floor = _holdFloor;
    final nodeX = _holdNodeX, nodeY = _holdNodeY;
    final bearing = (fromIdx != null) ? g.bearingToNode(floor, fromIdx, toIndex) : 0.0;
    final instantPx = _catchUpInstantM * _pixelsPerMeter;
    final applyPx =
        _pendingPx <= instantPx ? _pendingPx : min(_pendingPx, _catchUpCapM * _pixelsPerMeter);

    final np = (fromIdx != null)
        ? g.advanceFromNodeAlongBranch(floor, fromIdx, toIndex, applyPx)
        : g.advanceAlongGraph(nodeX, nodeY, floor, bearing, applyPx);
    if (np != null) {
      _fusion.px = np.x;
      _fusion.py = np.y;
    } else {
      _fusion.onStep(stepMeters: applyPx / _pixelsPerMeter, mapHeadingDeg: bearing);
    }

    if (_pendingPx <= instantPx) {
      _pendingPx = 0;
      _releaseDrainPx = 0;
      _clearJunctionHold();
    } else {
      _pendingPx -= applyPx;
      _releaseDrainPx = _pendingPx; // remainder drains over the next steps
      _pendingPx = 0;
      _clearJunctionHold(); // hold ends; only the drain remains
      if (kDebugMode) {
        debugPrint('[Junction] RELEASE drain start, remaining='
            '${_releaseDrainPx.toStringAsFixed(0)}px');
      }
    }
  }

  // Reset the HOLD flags only (does NOT touch _pendingPx/_releaseDrainPx, so a
  // confirmed release can hand off to the drain). Hard cancels (floor change /
  // zone freeze / reseed) zero the bank explicitly alongside this call.
  void _clearJunctionHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    _holdingAtJunction = false;
    _holdNodeIndex = null;
    _holdLeadIndex = null;
    _holdStableCount = 0;
    _holdSteps = 0;
    _holdStartedAt = null;
    _holdLastHeading = null;
  }

  // End a stairs/elevator freeze: unfreeze + cancel the auto-release timer. The
  // marker stays where it is and same-floor PDR resumes on the next step.
  void _endFreeze() {
    _freezeTimer?.cancel();
    _freezeTimer = null;
    _frozenInZone = false;
    _freezeSteps = 0;
  }

  // Wall-clock freeze auto-release (fires even if PDR steps STOP): if still
  // frozen with no confirmed floor change, unfreeze and resume same-floor.
  void _onFreezeTimeout() {
    if (!mounted || !_frozenInZone) return;
    if (kDebugMode) {
      debugPrint('[Zone] AUTO-RELEASE (6 s timeout, no floor change) — resume');
    }
    _endFreeze();
  }

  // (Removed: PDR/stair-direction floor guessing. The FLOOR is now decided
  // solely by the fresh GNN in _applyGnnResult — it is ≈100% correct, whereas
  // inferring up/down from PDR confused the floor. PDR only moves the marker and
  // flags the stairs zone for faster fresh scans; cached scans never decide.)

  // Idempotently starts compass + PDR + the heading ticker (no fusion reset).
  void _startSensors() {
    unawaited(WalkableGraph.instance.ensureLoaded());
    if (!_compass.headingCalibrated) {
      unawaited(_compass.loadPersistedOffset());
    }
    if (!_compass.running) _compass.start();
    if (!_pdr.running) {
      _pdr.resetSteps();
      _pdrAppliedStepCount = 0;
      _pdr.start(_onPdrStep);
    }
    _startHeadingTicker();
  }

  // ── Arrow display smoothing (decoupled from the MOVEMENT heading) ─────────
  // The on-map arrow shows this stabilised value; the marker keeps moving on
  // the raw calibrated heading (`_compass.mapHeadingDeg`) per PDR step, so
  // smoothing the arrow can never slow the marker down.
  double? _displayHeadingDeg;
  int _displayJumpTicks = 0;
  static const double _displayDeadbandDeg = 4.0; // ignore sub-deadband jitter
  static const double _displayAlpha = 0.30; // circular EMA toward target
  static const double _displayMaxStepDeg = 10.0; // hard cap per tick → no jumps
  static const double _displayJumpDeg = 50.0; // a bigger sudden change must…
  static const int _displayJumpHoldTicks = 2; // …persist this many ticks first

  /// Pure display-heading smoother: deadband (kills standing-still micro-jitter)
  /// + circular EMA (smooth follow) + per-tick SLEW CAP (the arrow can never
  /// move more than [maxStepDeg] in one tick, so it never visibly "jumps") +
  /// spike-hold (a sudden > [jumpDeg] change is ignored until it persists
  /// [holdTicks] ticks, rejecting transient magnetic spikes; once confirmed it
  /// keeps easing without stuttering). Returns the new displayed heading + the
  /// updated consecutive-jump counter. MOVEMENT never calls this — only the
  /// arrow — so it can be as smooth as we like without making the marker laggy.
  static ({double heading, int jumpTicks}) smoothDisplayHeading({
    required double? current,
    required double target,
    required int jumpTicks,
    double deadbandDeg = _displayDeadbandDeg,
    double alpha = _displayAlpha,
    double maxStepDeg = _displayMaxStepDeg,
    double jumpDeg = _displayJumpDeg,
    int holdTicks = _displayJumpHoldTicks,
  }) {
    if (current == null) return (heading: target, jumpTicks: 0);
    final delta = _signedAngleDeg(target - current);
    final ad = delta.abs();
    if (ad < deadbandDeg) return (heading: current, jumpTicks: 0);
    if (ad > jumpDeg && jumpTicks + 1 < holdTicks) {
      return (heading: current, jumpTicks: jumpTicks + 1); // still holding spike
    }
    // EMA toward the target, but never move more than maxStepDeg in one tick.
    final step = (delta * alpha).clamp(-maxStepDeg, maxStepDeg);
    final next = CompassService.normalizeDeg(current + step);
    // Stay "committed" (counter pinned at holdTicks) while a confirmed large
    // turn is still resolving, so we don't re-hold mid-rotation and stutter.
    final jt = ad > jumpDeg ? holdTicks : 0;
    return (heading: next, jumpTicks: jt);
  }

  // Signed smallest angle in degrees, (−180 .. 180].
  static double _signedAngleDeg(double d) {
    d %= 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  // Pumps the live map-heading (~6.7 Hz) so the marker arrow rotates in real
  // time even while the user is standing still.
  void _startHeadingTicker() {
    _headingTimer?.cancel();
    _headingTimer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (!_compass.hasFix) return;
      final corrected = _compass.correctedHeadingDeg; // map + offset (arrow+move)
      final mapH = _compass.mapHeadingDeg; // pre-offset map heading [log]
      final raw = _compass.headingDeg; // raw magnetic
      // Stabilise the DISPLAYED arrow only; movement uses the corrected heading
      // directly per step, so display smoothing never slows the marker.
      final sm = smoothDisplayHeading(
          current: _displayHeadingDeg,
          target: corrected,
          jumpTicks: _displayJumpTicks);
      _displayHeadingDeg = sm.heading;
      _displayJumpTicks = sm.jumpTicks;
      final disp = sm.heading;
      final prevDisp = state.displayHeadingDeg;
      final prevRaw = state.rawMagneticDeg;
      final changed = prevDisp == null ||
          _angleDiffAbs(disp, prevDisp) >= 1.0 ||
          prevRaw == null ||
          _angleDiffAbs(raw, prevRaw) >= 2.0;
      if (changed || state.headingCalibrated != _compass.headingCalibrated) {
        state = state.copyWith(
          liveHeadingDeg: corrected,
          mapHeadingDeg: mapH,
          headingOffsetDeg: _compass.headingOffsetDeg,
          displayHeadingDeg: disp,
          rawMagneticDeg: raw,
          headingUsingTable: _compass.usingTable,
          headingUsingLinearFit: _compass.usingLinearFit,
          headingCalibrated: _compass.headingCalibrated,
        );
      }
    });
  }

  double _angleDiffAbs(double a, double b) {
    var d = (a - b).abs() % 360;
    if (d > 180) d = 360 - d;
    return d;
  }

  // Pixel anchor to seed the marker from a Wi-Fi/GNN result: the predicted
  // room's measured door (preferred), else the server's corridor source pixel.
  (double, double)? _seedAnchorFor(LocalizationResult result) {
    final a = RoomAnchors.resolve(result.location, result.floor);
    if (a != null) return a;
    if (result.sourcePx != null && result.sourcePy != null) {
      // Server source pixel is OLD-space → bridge onto the new image.
      return MapCalibration.oldPixelToNew(
          result.sourcePx!, result.sourcePy!, result.floor);
    }
    return null;
  }

  // Destination door anchor on [floor] (for the soft direction prior), or null.
  (double, double)? _destAnchorOnFloor(int floor) {
    final dest = state.destination;
    if (dest == null || dest.floor != floor) return null;
    final rn = dest.roomNumber;
    if (rn != null) return RoomAnchors.resolve('Room$rn', floor);
    return null;
  }

  // Perpendicular distance (metres) from the current fused position to the
  // active route on the current floor, or null if no route / no position.
  double? _liveOffRouteMeters() {
    final path = state.path;
    if (path == null || path.path.isEmpty) return null;
    if (_fusion.px == null || _fusion.py == null) return null;
    final proj =
        _projectPointToPathDistance(_fusion.px!, _fusion.py!, _fusion.floor);
    if (proj == null) return null;
    return proj.distancePx / _pixelsPerMeter;
  }

  // ── Map-matching against the A* walkable graph (ALL corridors) ──
  // The PDR position moves freely; if it strays beyond a corridor's width from
  // EVERY walkable edge (i.e. into a wall), we pull the EXCESS back to the band
  // edge of the nearest walkable edge — so along-corridor motion stays free but
  // the marker can't penetrate walls. The destination room is exempt so the user
  // can still walk into it. Returns true if the position was adjusted.
  bool _applyMapConstraints() {
    final cx = _fusion.px, cy = _fusion.py;
    if (cx == null || cy == null) return false;
    final floor = _fusion.floor;

    // 1) Never leave the floor-plan image.
    final cfg = FloorConfigs.forFloor(floor);
    var x = cx.clamp(0.0, cfg.imageWidth).toDouble();
    var y = cy.clamp(0.0, cfg.imageHeight).toDouble();
    var snapped = (x != cx || y != cy);

    // 2) LIGHT safety only: leave the marker where the heading put it unless it
    // has drifted GROSSLY off every walkable edge (deep inside a wall block).
    // Then remove only the excess beyond the safety radius — never a tight
    // centreline snap — so heading-driven movement is not blocked.
    final g = WalkableGraph.instance;
    if (g.hasFloor(floor)) {
      final near = g.nearestPoint(x, y, floor);
      final tolPx = _safetyMaxOffGraphM * _pixelsPerMeter;
      if (near != null && near.distPx > tolPx) {
        final destA = _destAnchorOnFloor(floor);
        final nearDest = destA != null &&
            sqrt(pow(x - destA.$1, 2) + pow(y - destA.$2, 2)) <
                _doorExemptM * _pixelsPerMeter;
        if (!nearDest) {
          final dx = x - near.x, dy = y - near.y;
          final d = sqrt(dx * dx + dy * dy);
          if (d > 0.001) {
            final s = tolPx / d; // pull back to the safety radius, no further
            x = near.x + dx * s;
            y = near.y + dy * s;
            snapped = true;
          }
        }
      }
    }

    _fusion.px = x;
    _fusion.py = y;
    return snapped;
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
