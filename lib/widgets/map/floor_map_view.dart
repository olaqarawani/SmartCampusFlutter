import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../config/app_colors.dart';
import '../../config/floor_config.dart';
import '../../models/navigation_path.dart';

/// Indoor floor-plan viewer.
///
/// IMPORTANT (localization safety): the floor-plan raster, its pixel
/// dimensions, the `RoomPixels` table and the [_imgPxToWidget] mapping below are
/// the single source of truth for navigation and are intentionally left
/// untouched. All enhancements here are presentation-only (a floating surface,
/// shadows, route styling, markers and view controls) and never move, hide or
/// distort the map image, its room numbers, stairs, elevator, doors or walls.
/// Zoom / pan / rotate are pure view transforms — they do not change the image
/// size or the coordinate system.
class FloorMapView extends StatefulWidget {
  final FloorConfig floorConfig;

  // Navigation overlays
  final List<PathPoint>? pathPoints;
  // ⭐ userX/userY = pixel positions in the floor plan image
  // (caller looks them up from RoomPixels.get(floor, roomNumber))
  final double? userX;
  final double? userY;
  final double? destX;
  final double? destY;
  // Map-aligned heading (0 = image-up, clockwise positive). When non-null the
  // user marker is drawn as an ARROW pointing this way; otherwise a plain dot.
  final double? userHeadingDeg;

  /// Show the floating zoom / recenter / rotate control cluster.
  final bool showControls;
  final BoxFit fit;
  final double minScale;
  final bool allowRotation;

  const FloorMapView({
    super.key,
    required this.floorConfig,
    this.pathPoints,
    this.userX,
    this.userY,
    this.destX,
    this.destY,
    this.userHeadingDeg,
    this.showControls = true,
    this.fit = BoxFit.contain,
    this.minScale = 0.5,
    this.allowRotation = true,
  }) : assert(minScale > 0 && minScale <= 1);

  @override
  State<FloorMapView> createState() => _FloorMapViewState();
}

class _FloorMapViewState extends State<FloorMapView>
    with TickerProviderStateMixin {
  final TransformationController _transformController =
      TransformationController();

  static const double _maxScale = 5.0;

  // Animated matrix transitions (smooth zoom / recenter).
  late final AnimationController _zoomCtrl;
  Animation<Matrix4>? _matrixAnim;

  // Repeating driver for the "flowing" route dashes.
  late final AnimationController _flowCtrl;

  // Gesture bookkeeping for the unified pan / pinch-zoom / two-finger-rotate
  // handler (replaces InteractiveViewer so rotation can be done with fingers).
  // The full view transform — pan + zoom + rotation — lives in this single
  // matrix; markers/route are positioned in the *untransformed* space and
  // transform together with the image, so localization stays byte-for-byte
  // correct.
  Offset _lastFocal = Offset.zero;
  double _lastScale = 1.0;
  double _lastRotation = 0.0;

  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    _zoomCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..addListener(() {
        final a = _matrixAnim;
        if (a != null) _transformController.value = a.value;
      });
    _flowCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat();
  }

  @override
  void dispose() {
    _zoomCtrl.dispose();
    _flowCtrl.dispose();
    _transformController.dispose();
    super.dispose();
  }

  void _animateMatrixTo(Matrix4 target) {
    _matrixAnim = Matrix4Tween(
      begin: _transformController.value,
      end: target,
    ).animate(CurvedAnimation(parent: _zoomCtrl, curve: Curves.easeOutCubic));
    _zoomCtrl.forward(from: 0);
  }

  Offset _center() => _viewport == Size.zero
      ? Offset.zero
      : Offset(_viewport.width / 2, _viewport.height / 2);

  // Current view rotation (radians) decoded from the transform matrix.
  double _currentRotation() {
    final m = _transformController.value;
    return math.atan2(m.entry(1, 0), m.entry(0, 0));
  }

  // ── Finger gestures: pan (1 finger) + pinch-zoom & rotate (2 fingers) ──
  void _onScaleStart(ScaleStartDetails d) {
    _zoomCtrl.stop();
    _lastFocal = d.localFocalPoint;
    _lastScale = 1.0;
    _lastRotation = 0.0;
  }

  void _onScaleUpdate(ScaleUpdateDetails d) {
    final focal = d.localFocalPoint;

    // Incremental rotation since the last callback.
    final rotationDelta =
        widget.allowRotation ? d.rotation - _lastRotation : 0.0;
    _lastRotation = d.rotation;

    // Incremental scale, clamped so the total stays within [min, max].
    final currentScale = _transformController.value.getMaxScaleOnAxis();
    var scaleDelta = d.scale / _lastScale;
    _lastScale = d.scale;
    final projected = currentScale * scaleDelta;
    if (projected < widget.minScale) {
      scaleDelta = widget.minScale / currentScale;
    }
    if (projected > _maxScale) scaleDelta = _maxScale / currentScale;

    // Incremental pan (also absorbs focal-point shifts between callbacks).
    final panDelta = focal - _lastFocal;
    _lastFocal = focal;

    // Build the incremental screen-space transform and pre-multiply it onto
    // the current matrix (rotation & scale pivot about the gesture focus).
    final step = Matrix4.identity()
      ..translateByDouble(panDelta.dx, panDelta.dy, 0, 1)
      ..translateByDouble(focal.dx, focal.dy, 0, 1)
      ..rotateZ(rotationDelta)
      ..scaleByDouble(scaleDelta, scaleDelta, scaleDelta, 1)
      ..translateByDouble(-focal.dx, -focal.dy, 0, 1);

    _transformController.value = step.multiplied(_transformController.value);
  }

  void _zoomBy(double factor) {
    final current = _transformController.value.getMaxScaleOnAxis();
    final target = (current * factor).clamp(widget.minScale, _maxScale);
    final applied = target / current;
    if ((applied - 1).abs() < 0.001) return;
    final c = _center();
    final zoom = Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..scaleByDouble(applied, applied, applied, 1)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
    _animateMatrixTo(zoom.multiplied(_transformController.value));
  }

  // Rotate the view about the viewport centre (used by the rotate buttons).
  void _rotateAboutCenter(double radians) {
    final c = _center();
    final rot = Matrix4.identity()
      ..translateByDouble(c.dx, c.dy, 0, 1)
      ..rotateZ(radians)
      ..translateByDouble(-c.dx, -c.dy, 0, 1);
    _animateMatrixTo(rot.multiplied(_transformController.value));
  }

  void _recenter() => _animateMatrixTo(Matrix4.identity());

  // Ease rotation back to map-north while keeping the current zoom & pan.
  void _resetNorth() => _rotateAboutCenter(-_currentRotation());

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Seamless gray backdrop — the plan sits directly on it (same gray).
        const Positioned.fill(child: _MapBackdrop()),

        Positioned.fill(
          child: LayoutBuilder(
            builder: (context, constraints) {
              _viewport = Size(constraints.maxWidth, constraints.maxHeight);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                child: ClipRect(
                  child: AnimatedBuilder(
                    animation: _transformController,
                    builder: (context, child) => Transform(
                      transform: _transformController.value,
                      child: child,
                    ),
                    child: _MapWithOverlay(
                      floorConfig: widget.floorConfig,
                      pathPoints: widget.pathPoints,
                      userX: widget.userX,
                      userY: widget.userY,
                      destX: widget.destX,
                      destY: widget.destY,
                      userHeadingDeg: widget.userHeadingDeg,
                      availableSize: _viewport,
                      flow: _flowCtrl,
                      fit: widget.fit,
                    ),
                  ),
                ),
              );
            },
          ),
        ),

        if (widget.showControls) ...[
          _buildCompass(),
          _buildControls(),
        ],
      ],
    );
  }

  // ─── Compass (top-right): shows orientation, tap to reset north ───
  Widget _buildCompass() {
    return Positioned(
      top: 12,
      right: 12,
      child: _CircleButton(
        size: 44,
        onTap: _resetNorth,
        child: AnimatedBuilder(
          animation: _transformController,
          builder: (context, _) => Transform.rotate(
            angle: -_currentRotation(),
            child: const Icon(Icons.navigation,
                color: AppColors.destMarker, size: 22),
          ),
        ),
      ),
    );
  }

  // ─── Control cluster (bottom-right): rotate / zoom / recenter ───
  Widget _buildControls() {
    return Positioned(
      right: 12,
      bottom: 12,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ControlBar(
            children: [
              _ControlIcon(
                icon: Icons.rotate_left,
                tooltip: 'Rotate left',
                onTap: () => _rotateAboutCenter(-math.pi / 4),
              ),
              const _ControlDivider(),
              _ControlIcon(
                icon: Icons.rotate_right,
                tooltip: 'Rotate right',
                onTap: () => _rotateAboutCenter(math.pi / 4),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _ControlBar(
            children: [
              _ControlIcon(
                icon: Icons.add,
                tooltip: 'Zoom in',
                onTap: () => _zoomBy(1.35),
              ),
              const _ControlDivider(),
              _ControlIcon(
                icon: Icons.remove,
                tooltip: 'Zoom out',
                onTap: () => _zoomBy(1 / 1.35),
              ),
              const _ControlDivider(),
              _ControlIcon(
                icon: Icons.center_focus_strong,
                tooltip: 'Recenter',
                onTap: _recenter,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// Map + overlays (image is rendered EXACTLY as before — BoxFit.contain,
// centered. The coordinate mapping is byte-for-byte unchanged.)
// ═══════════════════════════════════════════════════════════════════
class _MapWithOverlay extends StatelessWidget {
  final FloorConfig floorConfig;
  final List<PathPoint>? pathPoints;
  final double? userX;
  final double? userY;
  final double? destX;
  final double? destY;
  final double? userHeadingDeg;
  final Size availableSize;
  final Animation<double> flow;
  final BoxFit fit;

  const _MapWithOverlay({
    required this.floorConfig,
    required this.pathPoints,
    required this.userX,
    required this.userY,
    required this.destX,
    required this.destY,
    required this.userHeadingDeg,
    required this.availableSize,
    required this.flow,
    required this.fit,
  });

  // ⭐ Convert image pixel → widget pixel
  // Image is shown with BoxFit.contain — we replicate the same scaling.
  // ⚠️ DO NOT MODIFY: this is the localization coordinate mapping.
  Offset _imgPxToWidget(double imgX, double imgY) {
    final imgW = floorConfig.imageWidth;
    final imgH = floorConfig.imageHeight;
    final widgetW = availableSize.width;
    final widgetH = availableSize.height;

    final scaleX = widgetW / imgW;
    final scaleY = widgetH / imgH;
    final scale = fit == BoxFit.cover
        ? (scaleX > scaleY ? scaleX : scaleY)
        : (scaleX < scaleY ? scaleX : scaleY);

    final displayedW = imgW * scale;
    final displayedH = imgH * scale;
    final offsetX = (widgetW - displayedW) / 2;
    final offsetY = (widgetH - displayedH) / 2;

    return Offset(offsetX + imgX * scale, offsetY + imgY * scale);
  }

  @override
  Widget build(BuildContext context) {
    final pointsOnThisFloor =
        pathPoints?.where((p) => p.floor == floorConfig.floor).toList() ?? [];

    return Stack(
      children: [
        // Background floor plan image — rendered exactly as before. It sits
        // directly on the gray backdrop (same gray as the plan) so there is no
        // visible seam / floating-card edge around it.
        Positioned.fill(
          child: Image.asset(
            floorConfig.imagePath,
            fit: fit,
            alignment: Alignment.center,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) => _buildPlaceholder(),
          ),
        ),

        // Path line (drawn over the map) — raw server route, unchanged.
        if (pointsOnThisFloor.length >= 2)
          Positioned.fill(
            child: CustomPaint(
              painter: _PathPainter(
                points: pointsOnThisFloor,
                imgPxToWidget: _imgPxToWidget,
                flow: flow,
              ),
            ),
          ),

        // User marker (source / live)
        if (userX != null && userY != null) _buildUserMarker(),
        // Destination marker
        if (destX != null && destY != null) _buildDestMarker(),
      ],
    );
  }

  Widget _buildPlaceholder() => Container(
        width: 300,
        height: 400,
        decoration: BoxDecoration(
          color: AppColors.cardBg.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Center(
          child: Text(
            '${floorConfig.name}\nImage not found',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );

  Widget _buildUserMarker() {
    final pos = _imgPxToWidget(userX!, userY!);
    const size = 40.0; // larger footprint to fit the pulse ring
    // estimatedPosition (fusion px/py) drives the layout; AnimatedPositioned is
    // the displayedPosition — it eases the marker between fused-position updates
    // so it glides smoothly instead of jumping on each PDR step / GNN correction.
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      left: pos.dx - size / 2,
      top: pos.dy - size / 2,
      width: size,
      height: size,
      child: _UserMarker(headingDeg: userHeadingDeg, size: size),
    );
  }

  Widget _buildDestMarker() {
    final pos = _imgPxToWidget(destX!, destY!);
    const pin = 34.0;
    // Anchor identical to before: the pin tip sits on the destination pixel.
    return Positioned(
      left: pos.dx - pin / 2,
      top: pos.dy - pin,
      width: pin,
      height: pin,
      child: const _DestMarker(size: pin),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// Route line — soft glow + white casing + amber core + flowing dashes.
// Geometry of the route is unchanged; only its styling is richer.
// ═══════════════════════════════════════════════════════════════════
class _PathPainter extends CustomPainter {
  final List<PathPoint> points;
  final Offset Function(double, double) imgPxToWidget;
  final Animation<double> flow;

  _PathPainter({
    required this.points,
    required this.imgPxToWidget,
    required this.flow,
  }) : super(repaint: flow);

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;

    final path = Path();
    final first = imgPxToWidget(points.first.x, points.first.y);
    path.moveTo(first.dx, first.dy);
    for (int i = 1; i < points.length; i++) {
      final p = imgPxToWidget(points[i].x, points[i].y);
      path.lineTo(p.dx, p.dy);
    }

    // Soft glow underneath
    final glow = Paint()
      ..color = AppColors.routeLine.withValues(alpha: 0.20)
      ..strokeWidth = 9
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawPath(path, glow);

    // White casing (kept slim so it never covers walls / room numbers)
    final casing = Paint()
      ..color = AppColors.white.withValues(alpha: 0.95)
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, casing);

    // Amber core
    final core = Paint()
      ..color = AppColors.routeLine
      ..strokeWidth = 3.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, core);

    // Flowing highlight dashes that travel along the route
    final flowPaint = Paint()
      ..color = AppColors.white.withValues(alpha: 0.9)
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const period = 26.0;
    const dash = 10.0;
    final shift = flow.value * period;
    for (final metric in path.computeMetrics()) {
      double d = -period + shift;
      while (d < metric.length) {
        final start = d < 0 ? 0.0 : d;
        final end = math.min(d + dash, metric.length);
        if (end > start) {
          canvas.drawPath(metric.extractPath(start, end), flowPaint);
        }
        d += period;
      }
    }

    // Endpoint dot at the start of the route
    canvas.drawCircle(
      first,
      4.5,
      Paint()..color = AppColors.routeLine,
    );
    canvas.drawCircle(
      first,
      4.5,
      Paint()
        ..color = AppColors.white
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _PathPainter old) =>
      old.points != points; // flow handled via `repaint:`
}

// ═══════════════════════════════════════════════════════════════════
// Markers
// ═══════════════════════════════════════════════════════════════════

/// User marker: an ARROW that points along the map-aligned heading
/// (0 = image-up, clockwise) when live, or a forest-green "you are here" dot
/// when there is no heading (source / manual). Rotation animates along the
/// SHORTEST path (so 350°→10° turns +20°, not −340°).
class _UserMarker extends StatefulWidget {
  final double? headingDeg; // null => directionless dot
  final double size;
  const _UserMarker({required this.headingDeg, required this.size});

  @override
  State<_UserMarker> createState() => _UserMarkerState();
}

class _UserMarkerState extends State<_UserMarker> {
  double _turns = 0; // continuous, accumulated for shortest-path rotation

  @override
  void initState() {
    super.initState();
    if (widget.headingDeg != null) _turns = (widget.headingDeg! % 360) / 360.0;
  }

  @override
  void didUpdateWidget(covariant _UserMarker old) {
    super.didUpdateWidget(old);
    final h = widget.headingDeg;
    if (h == null) return;
    final target = (h % 360) / 360.0; // [0,1)
    final curFrac = _turns - _turns.floorToDouble();
    var delta = target - curFrac;
    if (delta > 0.5) delta -= 1.0;
    if (delta < -0.5) delta += 1.0;
    final next = _turns + delta;
    if (next != _turns) setState(() => _turns = next);
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.headingDeg != null;
    final color = live ? AppColors.userMarker : AppColors.sourceMarker;
    const core = 18.0;

    final dot = Container(
      width: core,
      height: core,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.white, width: 2.5),
        boxShadow: [
          BoxShadow(
              color: color.withValues(alpha: 0.5),
              blurRadius: 8,
              spreadRadius: 1),
        ],
      ),
      child: live
          // Icons.navigation points UP by default → rotating aims it on heading.
          ? const Icon(Icons.navigation, color: AppColors.white, size: 11)
          : null,
    );

    return Stack(
      alignment: Alignment.center,
      children: [
        _PulseRing(color: color, size: widget.size),
        if (live)
          AnimatedRotation(
            turns: _turns,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            child: dot,
          )
        else
          dot,
      ],
    );
  }
}

/// Destination marker: a red pin whose tip sits on the destination pixel, with
/// a soft pulsing halo at the base.
class _DestMarker extends StatelessWidget {
  final double size;
  const _DestMarker({required this.size});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.bottomCenter,
      children: [
        _PulseRing(color: AppColors.destMarker, size: size * 0.72),
        Icon(
          Icons.location_on,
          color: AppColors.destMarker,
          size: size,
          shadows: [
            Shadow(
              color: AppColors.destMarker.withValues(alpha: 0.45),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
      ],
    );
  }
}

/// A soft expanding ring used behind markers to draw the eye without obscuring
/// the map underneath.
class _PulseRing extends StatefulWidget {
  final Color color;
  final double size;
  const _PulseRing({required this.color, required this.size});

  @override
  State<_PulseRing> createState() => _PulseRingState();
}

class _PulseRingState extends State<_PulseRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = _c.value;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: widget.color.withValues(alpha: (1 - t) * 0.28),
          ),
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// Map background — a FLAT fill of the exact gray baked into the floor-plan
// PNGs, so the plan (and its empty margins) dissolve into the background
// instead of reading as a separate image placed on a card.
// ═══════════════════════════════════════════════════════════════════
class _MapBackdrop extends StatelessWidget {
  const _MapBackdrop();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: AppColors.floorMapBackground);
  }
}

// ═══════════════════════════════════════════════════════════════════
// Control widgets
// ═══════════════════════════════════════════════════════════════════
class _ControlBar extends StatelessWidget {
  final List<Widget> children;
  const _ControlBar({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: AppColors.e2,
        border: Border.all(color: AppColors.hairline),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

class _ControlDivider extends StatelessWidget {
  const _ControlDivider();
  @override
  Widget build(BuildContext context) =>
      Container(width: 26, height: 1, color: AppColors.hairline);
}

class _ControlIcon extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _ControlIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkResponse(
        onTap: onTap,
        radius: 24,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Icon(icon, size: 20, color: AppColors.primaryDark),
        ),
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  final double size;
  final Widget child;
  final VoidCallback onTap;
  const _CircleButton({
    required this.size,
    required this.child,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.white,
        boxShadow: AppColors.e2,
        border: Border.all(color: AppColors.hairline),
      ),
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: Center(child: child),
        ),
      ),
    );
  }
}
