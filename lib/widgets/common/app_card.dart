import 'package:flutter/material.dart';
import '../../config/app_colors.dart';
import '../../config/app_constants.dart';

/// Soft elevated surface used across screens for a consistent card style.
///
/// Purely presentational. When [onTap] is provided the ripple is clipped to the
/// rounded shape and the drop shadow is preserved.
class AppCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final Color? color;
  final double radius;
  final List<BoxShadow> shadow;
  final Border? border;
  final VoidCallback? onTap;
  final Color? hoverColor;

  const AppCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(12),
    this.margin,
    this.color,
    this.radius = AppConstants.cardRadius,
    this.shadow = AppColors.e1,
    this.border,
    this.onTap,
    this.hoverColor,
  });

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(radius);
    final inner = Padding(padding: padding, child: child);

    Widget card;
    if (onTap != null) {
      card = DecoratedBox(
        decoration: BoxDecoration(borderRadius: r, boxShadow: shadow),
        child: Material(
          color: color ?? AppColors.white,
          borderRadius: r,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            hoverColor: hoverColor,
            splashColor: AppColors.primary.withValues(alpha: 0.08),
            child: border != null
                ? DecoratedBox(
                    decoration: BoxDecoration(borderRadius: r, border: border),
                    child: inner,
                  )
                : inner,
          ),
        ),
      );
    } else {
      card = Container(
        decoration: BoxDecoration(
          color: color ?? AppColors.white,
          borderRadius: r,
          boxShadow: shadow,
          border: border,
        ),
        child: inner,
      );
    }

    return margin != null ? Padding(padding: margin!, child: card) : card;
  }
}
