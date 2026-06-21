import 'package:flutter/material.dart';
import '../../config/app_colors.dart';

/// The Smart Campus Navigator brand mark.
///
/// Prefers the full circular logo at `assets/images/app_logo.png` (the one in
/// the design references). If that file hasn't been added yet it falls back to
/// the existing Birzeit tree mark, and finally to a drawn placeholder — so the
/// UI always renders cleanly and automatically upgrades once the logo is added.
class AppLogo extends StatelessWidget {
  final double size;

  const AppLogo({super.key, this.size = 120});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        'assets/images/app_logo.png',
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Image.asset(
          'assets/images/birzeit_university_logo.png',
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => _Placeholder(size: size),
        ),
      ),
    );
  }
}

class _Placeholder extends StatelessWidget {
  final double size;
  const _Placeholder({required this.size});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.white,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.primary, width: 3),
        boxShadow: AppColors.e1,
      ),
      child: Icon(
        Icons.location_on,
        size: size * 0.5,
        color: AppColors.primary,
      ),
    );
  }
}
