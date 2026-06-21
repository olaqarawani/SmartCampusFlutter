// screens/navigation/navigation_screen.dart
//
// Navigation screen — Live/Manual mode
// - Manual: المستخدم يختار موقعه يدوياً (للاختبار في البيت)
// - Live: WiFi scan تلقائي كل 3 ثواني

import 'package:flutter/material.dart' hide NavigationMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../config/app_colors.dart';
import '../../config/floor_config.dart';
import '../../models/room.dart';
import '../../providers/navigation_provider.dart';
import '../../services/api_service.dart';
import '../../services/walkable_graph.dart';
import '../../widgets/map/floor_map_view.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/app_header.dart';
import '../../widgets/common/gradient_button.dart';
import '../../widgets/common/app_message.dart';
import '../diagnostics/test_10_heading_map_calibration.dart';

class NavigationScreen extends ConsumerStatefulWidget {
  final Room destination;

  const NavigationScreen({super.key, required this.destination});

  @override
  ConsumerState<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends ConsumerState<NavigationScreen> {
  int _displayedFloor = 0;
  late final NavigationNotifier _navigationNotifier;
  bool _allowPop = false;
  bool _isHandlingPop = false;

  @override
  void initState() {
    super.initState();
    _navigationNotifier = ref.read(navigationProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _navigationNotifier.setDestination(widget.destination);
      _displayedFloor = widget.destination.floor;
    });
  }

  Future<void> _onStartNavigation() async {
    final notifier = ref.read(navigationProvider.notifier);
    final state = ref.read(navigationProvider);

    if (!state.hasLocation) {
      AppMessage.warning('Please set your current location first.');
      return;
    }
    // Show the SOURCE floor immediately so the marker stays at the user's
    // location (not the destination) while the route computes.
    if (state.currentFloor != null) {
      setState(() => _displayedFloor = state.currentFloor!);
    }
    await notifier.calculatePath();
    if (!mounted) return;
    // بعد ما يحسب المسار، خلي الخريطة تعرض طابق الـ source
    final newState = ref.read(navigationProvider);
    if (newState.path != null && newState.path!.path.isNotEmpty) {
      setState(() => _displayedFloor = newState.path!.path.first.floor);
    }
  }

  Future<void> _onStartLive() async {
    final ok = await ref.read(navigationProvider.notifier).startLiveMode();
    if (!mounted) return;
    if (!ok) {
      AppMessage.error('Failed to start Wi-Fi scanning. Check permissions.');
    }
  }

  Future<void> _onRefreshLocationOnce() async {
    final ok = await ref
        .read(navigationProvider.notifier)
        .refreshCurrentLocationOnce();
    if (!mounted) return;
    final state = ref.read(navigationProvider);
    if (ok && state.liveFloor != null) {
      setState(() => _displayedFloor = state.liveFloor!);
      return;
    }
    if (!ok) {
      AppMessage.error(
        'Failed to refresh location. Try again in a few seconds.',
      );
    }
  }

  Future<void> _onPickManualLocation() async {
    final picked = await _showRoomPicker();
    if (!mounted) return;
    if (picked != null) {
      ref.read(navigationProvider.notifier).setUserLocation(picked);
      setState(() => _displayedFloor = picked.floor);
    }
  }

  Future<Room?> _showRoomPicker() async {
    return showModalBottomSheet<Room>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          maxChildSize: 0.9,
          expand: false,
          builder: (_, scrollCtrl) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Icon(Icons.my_location, color: AppColors.accent),
                      const SizedBox(width: 8),
                      const Text(
                        'I am at...',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                Expanded(child: _buildRoomList(scrollCtrl, ctx)),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildRoomList(ScrollController ctrl, BuildContext ctx) {
    return FutureBuilder<List<Room>>(
      future: _loadAllRooms(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snap.hasError || !snap.hasData) {
          return Center(child: Text('Error: ${snap.error}'));
        }
        final allRooms = snap.data!;
        return ListView.builder(
          controller: ctrl,
          itemCount: allRooms.length,
          itemBuilder: (_, i) {
            final r = allRooms[i];
            return ListTile(
              leading: CircleAvatar(
                backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                child: Text(
                  'F${r.floor}',
                  style: const TextStyle(
                    color: AppColors.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ),
              title: Text(r.roomNumber ?? r.name),
              subtitle: Text(r.roomNumber == null ? r.type : r.name),
              onTap: () => Navigator.pop(ctx, r),
            );
          },
        );
      },
    );
  }

  Future<List<Room>> _loadAllRooms() async {
    final all = <Room>[];
    for (int f = 0; f < 5; f++) {
      try {
        final rooms = await ApiService().getRooms(floor: f);
        all.addAll(rooms);
      } catch (_) {}
    }
    all.sort((a, b) {
      final c = a.floor.compareTo(b.floor);
      if (c != 0) return c;
      return (a.roomNumber ?? a.name).compareTo(b.roomNumber ?? b.name);
    });
    return all;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(navigationProvider);

    // Trust the GNN floor: when the live floor changes (user took stairs/lift),
    // follow it on the map so the user is never stuck viewing the old floor.
    ref.listen<int?>(navigationProvider.select((s) => s.liveFloor),
        (prev, next) {
      if (next != null &&
          next != _displayedFloor &&
          ref.read(navigationProvider).mode == NavigationMode.live) {
        setState(() => _displayedFloor = next);
      }
    });

    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _isHandlingPop) return;
        _isHandlingPop = true;
        _navigationNotifier.reset();
        setState(() => _allowPop = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop(result);
        });
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppHeader(
          title:
              'To ${widget.destination.roomNumber ?? widget.destination.name}',
          showBackButton: true,
        ),
        body: Column(
          children: [
            // ─── Mode Toggle (مدمج مع status) ───
            _buildTopBar(state),

            // ─── Floor Tabs ───
            if (state.path != null && state.path!.path.isNotEmpty)
              _buildFloorTabs(state),

            // ─── Map (الجزء الأكبر) ───
            Expanded(child: _buildMap(state)),

            // ─── Bottom Action Bar ───
            _buildBottomBar(state),
          ],
        ),
      ),
    );
  }

  // ═══════════════════════════════════════════════════
  // Top bar: mode toggle + status (compact)
  // ═══════════════════════════════════════════════════
  Widget _buildTopBar(NavigationState state) {
    final isLive = state.mode == NavigationMode.live;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Column(
        children: [
          _modeToggle(state),
          const SizedBox(height: 10),
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: _endpoint(
                    color: AppColors.sourceMarker,
                    label: 'You are here',
                    value: _currentLocationText(state),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: isLive
                      ? _miniRefresh(state)
                      : const Icon(Icons.arrow_forward_rounded,
                          size: 16, color: AppColors.textLight),
                ),
                Expanded(
                  child: _endpoint(
                    color: AppColors.destMarker,
                    label: 'Destination',
                    alignEnd: true,
                    value: Text(
                      widget.destination.roomNumber ?? widget.destination.name,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (state.isRerouting)
            _banner(
                Icons.route, 'Off route — recalculating…', AppColors.warning),
          if (state.arrivedAtDestination)
            _banner(Icons.check_circle, 'You have arrived at your destination',
                AppColors.success),
          if (state.error != null)
            _banner(Icons.error_outline, state.error!, AppColors.error),
        ],
      ),
    );
  }

  Widget _modeToggle(NavigationState state) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.cardMint,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _modeButton(
              label: 'Manual',
              icon: Icons.touch_app,
              selected: state.mode == NavigationMode.manual,
              onTap: () => ref
                  .read(navigationProvider.notifier)
                  .setMode(NavigationMode.manual),
            ),
          ),
          Expanded(
            child: _modeButton(
              label: 'Live (WiFi)',
              icon: Icons.wifi,
              selected: state.mode == NavigationMode.live,
              onTap: () {
                ref
                    .read(navigationProvider.notifier)
                    .setMode(NavigationMode.live);
                _onStartLive();
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _endpoint({
    required Color color,
    required String label,
    required Widget value,
    bool alignEnd = false,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        value,
      ],
    );
  }

  Widget _miniRefresh(NavigationState state) {
    return InkResponse(
      onTap: state.isScanning ? null : _onRefreshLocationOnce,
      radius: 22,
      child: Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: AppColors.accent.withValues(alpha: 0.14),
          shape: BoxShape.circle,
        ),
        child: state.isScanning
            ? const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.accentDark),
              )
            : const Icon(Icons.refresh, color: AppColors.accentDark, size: 18),
      ),
    );
  }

  Widget _banner(IconData icon, String text, Color color) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 15),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: color,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeButton({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: selected ? AppColors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          boxShadow: selected ? AppColors.e1 : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 16,
                color:
                    selected ? AppColors.accentDark : AppColors.textSecondary),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: selected ? AppColors.ink : AppColors.textSecondary,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _currentLocationText(NavigationState state) {
    if (state.mode == NavigationMode.manual) {
      if (state.userLocation == null) {
        return GestureDetector(
          onTap: _onPickManualLocation,
          child: const Text(
            'Tap to set your location',
            style: TextStyle(
              color: AppColors.accent,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        );
      }
      return GestureDetector(
        onTap: _onPickManualLocation,
        child: Text(
          '${state.userLocation!.roomNumber} (F${state.userLocation!.floor})',
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w500,
            fontSize: 13,
          ),
        ),
      );
    } else {
      if (state.liveX == null) {
        return Text(
          state.scanStatus ?? 'Scanning...',
          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
        );
      }
      final smoothedIcon = state.liveSmoothed ? ' ✓' : '';
      final stepsText = state.pdrSteps > 0 ? ' | 👟${state.pdrSteps}' : '';
      return Text(
        '${state.liveZone} (F${state.liveFloor}) '
        '${((state.liveConfidence ?? 0) * 100).toInt()}%$smoothedIcon$stepsText',
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w500,
          fontSize: 12,
        ),
      );
    }
  }

  // ═══════════════════════════════════════════════════
  // Floor tabs
  // ═══════════════════════════════════════════════════
  Widget _buildFloorTabs(NavigationState state) {
    final floorsInRoute = state.path!.path.map((p) => p.floor).toSet().toList()
      ..sort();
    if (floorsInRoute.length < 2) return const SizedBox.shrink();

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: floorsInRoute.length,
        itemBuilder: (_, i) {
          final fl = floorsInRoute[i];
          final selected = fl == _displayedFloor;
          return Padding(
            padding: const EdgeInsets.only(right: 6, top: 4),
            child: ChoiceChip(
              label: Text('F$fl', style: const TextStyle(fontSize: 12)),
              selected: selected,
              onSelected: (_) => setState(() => _displayedFloor = fl),
              selectedColor: AppColors.primary,
              labelStyle: TextStyle(
                color: selected ? AppColors.white : AppColors.textPrimary,
                fontWeight: FontWeight.bold,
              ),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          );
        },
      ),
    );
  }

  // ═══════════════════════════════════════════════════
  // Map — يأخذ كل المساحة المتاحة
  // ═══════════════════════════════════════════════════
  Widget _buildMap(NavigationState state) {
    final cfg = FloorConfigs.forFloor(_displayedFloor);

    double? userX, userY;
    double? destX, destY;
    double? heading; // map-aligned heading for the arrow (live PDR marker only)

    final userFloor = state.currentFloor;
    if (userFloor == _displayedFloor) {
      if (state.markerPx != null) {
        // PDR is running: show current walk position as a heading arrow.
        // The arrow uses the SMOOTHED display heading (stable, decoupled from
        // movement); falls back to the raw calibrated heading if not pumped yet.
        userX = state.markerPx;
        userY = state.markerPy;
        heading = state.displayHeadingDeg ?? state.liveHeadingDeg;
      } else if (state.path != null && state.path!.path.isNotEmpty) {
        // Path exists but no marker yet: show the SOURCE node, and ONLY if it is
        // on the displayed floor — never show the user at the destination floor.
        final src = state.path!.path.first;
        if (src.floor == _displayedFloor) {
          userX = src.x;
          userY = src.y;
        }
      } else if (state.userLocation != null &&
          state.userLocation!.floor == _displayedFloor) {
        // Manual mode, no path: show room door
        final rn = state.userLocation!.roomNumber;
        if (rn != null) {
          final p = RoomPixels.get(_displayedFloor, rn);
          if (p != null) {
            userX = p.$1;
            userY = p.$2;
          }
        }
      }
    }

    // ─── Destination marker: always on the room door ───
    if (widget.destination.floor == _displayedFloor) {
      final roomNumber = widget.destination.roomNumber;
      if (roomNumber != null) {
        final p = RoomPixels.get(_displayedFloor, roomNumber);
        if (p != null) {
          destX = p.$1;
          destY = p.$2;
        }
      }
    }

    // Seamless: same gray as the screen, no card chrome — the plan reads as
    // painted onto the background rather than a separate image on a card.
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          Positioned.fill(
            child: FloorMapView(
              floorConfig: cfg,
              pathPoints: state.path?.path,
              userX: userX,
              userY: userY,
              destX: destX,
              destY: destY,
              userHeadingDeg: heading,
            ),
          ),
          if (state.mode == NavigationMode.live && state.markerPx != null)
            Positioned(left: 10, top: 10, child: _buildDebugOverlay(state)),
          Positioned(left: 10, bottom: 10, child: _buildLegend(state)),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════
  // Live debug overlay — makes PDR/Wi-Fi behaviour visible on the map:
  // heading (+calibration), what last moved the marker, steps & PDR distance
  // since the last fix, scan freshness, and off-route distance.
  // ═══════════════════════════════════════════════════
  Widget _buildDebugOverlay(NavigationState state) {
    final h = state.liveHeadingDeg;
    final headingText = h == null
        ? '—'
        : '${h.toStringAsFixed(0)}° ${state.headingCalibrated ? "(map)" : "(raw)"}';
    final srcText = switch (state.lastCorrectionSource) {
      CorrectionSource.pdr => 'PDR step',
      CorrectionSource.wifiFresh => 'Wi-Fi fix',
      CorrectionSource.none => '—',
    };
    final freshText = state.lastScanFresh == null
        ? ''
        : (state.lastScanFresh! ? ' · scan fresh' : ' · scan cached');
    final offRoute = state.offRouteDistanceM;
    final lm = (state.markerPx != null && state.liveFloor != null)
        ? WalkableGraph.instance
            .nearestLandmark(state.markerPx!, state.markerPy!, state.liveFloor!)
        : null;
    final ctxLabel = switch (state.locationContext) {
      LocationContext.hCorridor => 'h-corridor',
      LocationContext.vCorridor => 'v-corridor',
      LocationContext.junction => 'junction',
      LocationContext.stairs => 'stairs',
      LocationContext.open => 'open',
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.explore, color: Colors.white, size: 13),
              const SizedBox(width: 4),
              Text('Heading $headingText',
                  style: const TextStyle(color: Colors.white, fontSize: 10)),
              const SizedBox(width: 8),
              InkWell(
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const Test10HeadingMapCalibrationScreen(),
                    ),
                  );
                  if (mounted) {
                    ref
                        .read(navigationProvider.notifier)
                        .reloadHeadingCalibration();
                  }
                },
                child: const Text(
                  'Calibrate',
                  style: TextStyle(
                    color: AppColors.accent,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // One-tap: stand in a straight corridor facing along it, then tap.
              InkWell(
                onTap: () async {
                  final b = await ref
                      .read(navigationProvider.notifier)
                      .calibrateHeadingToCorridor();
                  if (!mounted) return;
                  if (b == null) {
                    AppMessage.warning(
                      'Stand in a straight corridor first, then align.',
                    );
                  } else {
                    AppMessage.success(
                      'Heading aligned to corridor ${b.toStringAsFixed(0)} degrees.',
                    );
                  }
                },
                child: const Text(
                  'Align↧',
                  style: TextStyle(
                    color: AppColors.accent,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () =>
                    ref.read(navigationProvider.notifier).clearHeadingOffset(),
                child: const Text(
                  '×off',
                  style: TextStyle(color: Colors.white70, fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text('Moved by: $srcText$freshText',
              style: const TextStyle(color: Colors.white, fontSize: 10)),
          const SizedBox(height: 2),
          InkWell(
            onTap: () => ref
                .read(navigationProvider.notifier)
                .setGraphSnap(!state.graphSnap),
            child: Text(
              'movement: ${state.graphSnap ? "RAIL ✓ (locked to graph)" : "free PDR"}'
              '  · tap to toggle',
              style: TextStyle(
                color: state.graphSnap
                    ? Colors.lightGreenAccent
                    : Colors.orangeAccent,
                fontSize: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(height: 2),
          // Heading calibration verification: raw magnetic → calibrated (=arrow),
          // and which correction is active (linear FIT / piecewise TABLE /
          // Test-10 offset / none).
          Text(
            'rawMag ${state.rawMagneticDeg?.toStringAsFixed(0) ?? "—"}° → '
            'cal/arrow ${state.liveHeadingDeg?.toStringAsFixed(0) ?? "—"}° '
            '[${state.headingUsingLinearFit ? "FIT✓" : (state.headingUsingTable ? "TABLE" : (state.headingCalibrated ? "offset" : "raw!"))}]',
            style: TextStyle(
              color: state.headingUsingLinearFit
                  ? Colors.lightGreenAccent
                  : (state.headingUsingTable
                      ? Colors.yellowAccent
                      : Colors.orangeAccent),
              fontSize: 10,
            ),
          ),
          const SizedBox(height: 2),
          // Full heading chain: raw magnetic → calibrated FIT → smoothed arrow
          // → heading actually used to MOVE the marker (R1: arrow≠move only via
          // smoothing; movement still = compass).
          Text(
            'raw ${state.rawMagneticDeg?.toStringAsFixed(0) ?? "—"} → '
            'map ${state.mapHeadingDeg?.toStringAsFixed(0) ?? "—"} → '
            'corrected ${state.liveHeadingDeg?.toStringAsFixed(0) ?? "—"}° '
            '(off ${state.headingOffsetDeg.toStringAsFixed(0)}°) → '
            'arrow ${state.displayHeadingDeg?.toStringAsFixed(0) ?? "—"}',
            style: const TextStyle(color: Colors.white, fontSize: 10),
          ),
          const SizedBox(height: 2),
          // Walkable-graph context (READ-ONLY this round) + whether Round-2
          // corridor-assist WOULD engage here. Verify this matches reality.
          Text(
            'ctx: $ctxLabel'
            '${state.corridorDistPx != null ? "  d=${state.corridorDistPx!.toStringAsFixed(0)}px" : ""}'
            '  ·  assist ${state.corridorAssistWouldApply ? "yes" : "no"}',
            style: TextStyle(
              color: state.corridorAssistWouldApply
                  ? Colors.lightGreenAccent
                  : Colors.white70,
              fontSize: 10,
            ),
          ),
          const SizedBox(height: 2),
          // Marker position BEFORE vs AFTER the wall/graph constraint.
          Text(
            'pos pre(${state.prePx?.toStringAsFixed(0) ?? "—"},'
            '${state.prePy?.toStringAsFixed(0) ?? "—"}) → '
            'post(${state.markerPx?.toStringAsFixed(0) ?? "—"},'
            '${state.markerPy?.toStringAsFixed(0) ?? "—"})'
            '  ·  wall ${state.lastStepSnapped ? "corrected" : "—"}',
            style: TextStyle(
              color:
                  state.lastStepSnapped ? Colors.yellowAccent : Colors.white70,
              fontSize: 10,
            ),
          ),
          if (state.markerRecovering) ...[
            const SizedBox(height: 2),
            const Text(
              '↳ recovering — gliding along corridor',
              style: TextStyle(
                  color: Colors.lightGreenAccent,
                  fontSize: 10,
                  fontWeight: FontWeight.bold),
            ),
          ] else if (state.markerStuckAtWall) ...[
            const SizedBox(height: 2),
            const Text(
              '⚠ STUCK — heading into a wall; marker not advancing',
              style: TextStyle(
                  color: Colors.redAccent,
                  fontSize: 10,
                  fontWeight: FontWeight.bold),
            ),
          ],
          if (state.nearStairs) ...[
            const SizedBox(height: 2),
            const Text(
              '🪜 STAIRS zone — floor-transition (scanning faster)',
              style: TextStyle(
                  color: Colors.cyanAccent,
                  fontSize: 10,
                  fontWeight: FontWeight.bold),
            ),
          ],
          const SizedBox(height: 2),
          Text(
            '👟 detected ${state.pdrSteps} / applied ${state.pdrAppliedSteps}'
            '  ·  Δ${state.lastStepAppliedPx.toStringAsFixed(1)}px'
            '${state.lastStepSnapped ? " ⊥wall" : ""}',
            style: const TextStyle(color: Colors.white, fontSize: 10),
          ),
          Text(
            'PDR ${state.distSinceFixPx.toStringAsFixed(0)}px since last fix',
            style: const TextStyle(color: Colors.white70, fontSize: 10),
          ),
          if (state.lastScanFresh == false &&
              state.distSinceFixPx < 1 &&
              state.pdrSteps == 0) ...[
            const SizedBox(height: 2),
            const Text(
              '⚠ Cached Wi-Fi ignored & PDR not moving',
              style: TextStyle(color: Colors.orangeAccent, fontSize: 10),
            ),
          ],
          if (offRoute != null) ...[
            const SizedBox(height: 2),
            Text(
              'Off-route ${offRoute.toStringAsFixed(1)} m'
              '${offRoute > 2.5 ? "  ⚠ reroute" : ""}',
              style: TextStyle(
                color: offRoute > 2.5 ? Colors.orangeAccent : Colors.white,
                fontSize: 10,
              ),
            ),
          ],
          if (lm != null && lm.distPx < 150) ...[
            const SizedBox(height: 2),
            Text(
              'Near ${lm.label} (~${(lm.distPx / 24).toStringAsFixed(0)} m) — floor change?',
              style:
                  const TextStyle(color: Colors.lightBlueAccent, fontSize: 10),
            ),
          ],
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════
  // Bottom bar: action button + distance info
  // ═══════════════════════════════════════════════════
  Widget _buildBottomBar(NavigationState state) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
      decoration: const BoxDecoration(
        color: AppColors.white,
        boxShadow: [
          BoxShadow(
            color: Color(0x14233A2E),
            blurRadius: 16,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.path != null && state.path!.success) ...[
            Row(
              children: [
                _infoChip(Icons.straighten,
                    '${state.path!.distance.toStringAsFixed(0)} m'),
                const SizedBox(width: 8),
                _infoChip(Icons.directions_walk, '${state.path!.steps} pts'),
                const Spacer(),
                if (state.path!.instructions.isNotEmpty)
                  Flexible(
                    child: Text(
                      state.path!.instructions.first.text,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          _buildActionButton(state),
        ],
      ),
    );
  }

  Widget _infoChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.cardMint,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.primaryDark),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegend(NavigationState state) {
    final hasPath = state.path != null && state.path!.path.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.white.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(12),
        boxShadow: AppColors.e1,
        border: Border.all(color: AppColors.hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _legendRow(AppColors.sourceMarker, 'You'),
          const SizedBox(height: 4),
          _legendRow(AppColors.destMarker, 'Destination'),
          if (hasPath) ...[
            const SizedBox(height: 4),
            _legendRow(AppColors.routeLine, 'Route'),
          ],
        ],
      ),
    );
  }

  Widget _legendRow(Color c, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: const TextStyle(
            fontSize: 10.5,
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButton(NavigationState state) {
    if (state.isCalculating) {
      return const GradientButton(label: 'Calculating…', loading: true);
    }

    if (state.mode == NavigationMode.manual && state.userLocation == null) {
      return GradientButton(
        label: 'Set My Location',
        icon: Icons.my_location,
        onPressed: _onPickManualLocation,
      );
    }

    return GradientButton(
      label: state.path != null ? 'Recalculate' : 'Start Navigation',
      icon: Icons.navigation,
      onPressed: state.hasLocation ? _onStartNavigation : null,
    );
  }
}
