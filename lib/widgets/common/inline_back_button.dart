import 'package:flutter/material.dart';

import '../../config/app_colors.dart';

class InlineBackButton extends StatelessWidget {
  final VoidCallback onPressed;

  const InlineBackButton({
    super.key,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton.filledTonal(
      tooltip: 'Back',
      onPressed: onPressed,
      icon: const Icon(Icons.arrow_back, size: 24),
      color: AppColors.primary,
      style: IconButton.styleFrom(
        backgroundColor: AppColors.primaryLight,
      ),
    );
  }
}
