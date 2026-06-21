import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_constants.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/app_logo.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAuthAndNavigate();
    });
  }

  Future<void> _checkAuthAndNavigate() async {
    await Future.delayed(const Duration(milliseconds: 1500));

    if (!mounted) return;

    final state = ref.read(authProvider);
    if (state.status == AuthStatus.initial) {
      ref.listenManual(authProvider, (prev, next) {
        if (next.status != AuthStatus.initial && mounted) {
          _navigate(next.status);
        }
      });
    } else {
      _navigate(state.status);
    }
  }

  void _navigate(AuthStatus status) {
    if (status == AuthStatus.authenticated) {
      context.go('/home');
    } else {
      context.go('/login');
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final logoSize = (screenWidth * 0.78).clamp(250.0, 325.0);

    return Scaffold(
      backgroundColor: const Color(0xFFF8F8F8),
      body: SafeArea(
        child: Stack(
          children: [
            Align(
              alignment: const Alignment(0, -0.28),
              child: AppLogo(
                key: const Key('splash-app-logo'),
                size: logoSize,
              ),
            ),
            Align(
              alignment: const Alignment(0, 0.92),
              child: Column(
                key: const Key('splash-university-brand'),
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 54,
                    height: 44,
                    child: Image.asset(
                      'assets/images/birzeit_university_logo.png',
                      fit: BoxFit.contain,
                    ),
                  ),
                  const SizedBox(height: 7),
                  const Text(
                    AppConstants.universityName,
                    style: TextStyle(
                      color: Color(0xFF666666),
                      fontFamily: 'Arial',
                      fontSize: 13,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
