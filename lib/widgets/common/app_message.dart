import 'package:flutter/material.dart';

import '../../config/app_colors.dart';

enum AppMessageType { success, error, warning, info }

class AppMessage {
  AppMessage._();

  static final messengerKey = GlobalKey<ScaffoldMessengerState>();

  static void success(String message) =>
      show(message, type: AppMessageType.success);

  static void error(String message) =>
      show(message, type: AppMessageType.error);

  static void warning(String message) =>
      show(message, type: AppMessageType.warning);

  static void info(String message) => show(message, type: AppMessageType.info);

  static void show(
    String message, {
    AppMessageType type = AppMessageType.info,
  }) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;

    final (color, icon) = switch (type) {
      AppMessageType.success => (AppColors.success, Icons.check_circle_outline),
      AppMessageType.error => (AppColors.error, Icons.error_outline),
      AppMessageType.warning => (
          AppColors.warning,
          Icons.warning_amber_rounded
        ),
      AppMessageType.info => (AppColors.info, Icons.info_outline),
    };

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.white,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          padding: EdgeInsets.zero,
          elevation: 8,
          duration: const Duration(seconds: 3),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          content: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(color: color, width: 5),
              ),
            ),
            child: Row(
              children: [
                Icon(icon, color: color, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
  }
}
