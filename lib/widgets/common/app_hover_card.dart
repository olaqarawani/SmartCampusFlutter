import 'package:flutter/material.dart';

import '../../config/app_colors.dart';
import '../../config/app_constants.dart';

class AppHoverCard extends StatefulWidget {
  final Widget child;
  final Color color;
  final Color accent;
  final EdgeInsetsGeometry padding;

  const AppHoverCard({
    super.key,
    required this.child,
    this.color = AppColors.white,
    this.accent = AppColors.primary,
    this.padding = const EdgeInsets.all(18),
  });

  @override
  State<AppHoverCard> createState() => _AppHoverCardState();
}

class _AppHoverCardState extends State<AppHoverCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(0, _hovered ? -2 : 0, 0),
        padding: widget.padding,
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(AppConstants.cardRadius),
          border: Border.all(
            color: widget.accent.withValues(
              alpha: _hovered ? 0.20 : 0.09,
            ),
          ),
          boxShadow: _hovered ? AppColors.e2 : AppColors.e1,
        ),
        child: widget.child,
      ),
    );
  }
}
