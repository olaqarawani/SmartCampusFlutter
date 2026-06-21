import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'config/app_theme.dart';
import 'config/app_router.dart';
import 'widgets/common/app_message.dart';

void main() {
  runApp(
    const ProviderScope(
      child: SmartCampusApp(),
    ),
  );
}
 

class SmartCampusApp extends StatelessWidget {
  const SmartCampusApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Smart Campus Navigator',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      scaffoldMessengerKey: AppMessage.messengerKey,
      routerConfig: AppRouter.router,
    );
  }
}


