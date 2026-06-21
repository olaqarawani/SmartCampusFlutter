import 'package:flutter/material.dart';

import '../../config/app_colors.dart';
import 'birzeit_logo_mark.dart';

class AppHeader extends StatelessWidget implements PreferredSizeWidget {
  static const double toolbarHeight = 64;
  static const double horizontalPadding = 16;
  static const double logoSize = 40;
  static const double sideSlotWidth = 44;

  final String title;
  final bool showBackButton;
  final VoidCallback? onBack;
  final bool includeSafeArea;

  const AppHeader({
    super.key,
    this.title = 'Smart Campus Navigator',
    this.showBackButton = false,
    this.onBack,
    this.includeSafeArea = true,
  });

  @override
  Size get preferredSize => const Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final header = Container(
      height: toolbarHeight,
      padding: const EdgeInsets.symmetric(horizontal: horizontalPadding),
      color: AppColors.background,
      child: Stack(
  alignment: Alignment.center,
  children: [
    Positioned.fill(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: sideSlotWidth + 8,
        ),
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              title,
              maxLines: 1,
              textAlign: TextAlign.center,
              style: Theme.of(context).appBarTheme.titleTextStyle,
            ),
          ),
        ),
      ),
    ),

    if (showBackButton)
      Positioned(
        left: 0,
        child: SizedBox(
          width: sideSlotWidth,
          child: IconButton(
            tooltip: 'Back',
            onPressed: onBack ?? () => Navigator.of(context).maybePop(),
            icon: const Icon(
              Icons.arrow_back,
              color: AppColors.textPrimary,
              size: 24,
            ),
          ),
        ),
      ),

    if (!showBackButton)
      const Positioned(
        left: 0,
        child: SizedBox(
          width: sideSlotWidth,
        ),
      ),

    const Positioned(
      right: 0,
      child: SizedBox(
        width: sideSlotWidth,
        child: Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: logoSize,
            height: logoSize,
            child: BirzeitLogoMark(),
          ),
        ),
      ),
    ),
  ],
),
    );

    if (!includeSafeArea) return header;
    return SafeArea(bottom: false, child: header);
  }
}
