import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../config/app_colors.dart';
import '../../config/app_constants.dart';
import '../../models/app_user.dart';
import '../../providers/auth_provider.dart';
import '../../widgets/common/app_card.dart';
import '../../widgets/common/app_section.dart';
import '../../widgets/common/gradient_button.dart';

class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final authState = ref.watch(authProvider);
    final user = authState.user;
    final displayName = user?.fullName ?? user?.username ?? 'Guest User';

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            20,
            34,
            20,
            112,
          ),
          children: [
            _ProfileHeader(user: user, displayName: displayName),
            const SizedBox(height: AppConstants.sectionGap),
            const SectionTitle(title: 'Shortcuts'),
            _QuickActions(user: user),
            const SizedBox(height: AppConstants.sectionGap),
            const SectionTitle(title: 'Settings'),
            _SettingsActions(),
            const SizedBox(height: AppConstants.sectionGap),
            if (user != null)
              _SignOutButton(ref: ref)
            else
              _GuestLoginButton(ref: ref),
          ],
        ),
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  final AppUser? user;
  final String displayName;

  const _ProfileHeader({required this.user, required this.displayName});

  @override
  Widget build(BuildContext context) {
    final userLabel = user?.userTypeLabel ?? 'Guest';
    return AppCard(
      padding: const EdgeInsets.all(18),
      shadow: AppColors.e1,
      child: Row(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [AppColors.primary, AppColors.primaryDark],
              ),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Text(
              _initials(displayName),
              style: const TextStyle(
                color: AppColors.white,
                fontSize: 24,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                      ),
                ),
                if (user != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    user!.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    userLabel,
                    style: const TextStyle(
                      color: AppColors.primaryDark,
                      fontWeight: FontWeight.w800,
                      fontSize: 11.5,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _initials(String name) {
    final parts = name.trim().split(' ').where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts[0][0].toUpperCase();
    return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
  }
}

class _QuickActions extends StatelessWidget {
  final AppUser? user;

  const _QuickActions({required this.user});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          if (user?.canCreateEvents ?? false)
            SettingsTile(
              icon: Icons.event_note,
              title: 'My Events',
              enlarged: true,
              onTap: () => context.push('/events/my'),
            ),
          if (user?.isAdmin ?? false)
            SettingsTile(
              icon: Icons.admin_panel_settings,
              title: 'Admin Panel',
              enlarged: true,
              onTap: () => context.push('/admin'),
            ),
          SettingsTile(
            icon: Icons.route_outlined,
            title: 'Outdoor Navigation',
            enlarged: true,
            onTap: () => context.push('/outdoor-navigation'),
          ),
        ],
      ),
    );
  }
}

class _SettingsActions extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          SettingsTile(
            icon: Icons.science_outlined,
            title: 'Diagnostics',
            enlarged: true,
            onTap: () => context.push('/diagnostics'),
          ),
          SettingsTile(
            icon: Icons.privacy_tip_outlined,
            title: 'Privacy Policy',
            enlarged: true,
            onTap: () => context.push('/privacy-policy'),
          ),
          SettingsTile(
            icon: Icons.info_outline,
            title: 'About Smart Campus Navigator',
            enlarged: true,
            onTap: () {
              showAboutDialog(
                context: context,
                applicationName: 'Smart Campus Navigator',
                applicationVersion: '1.0.0',
                applicationLegalese: '2026 Birzeit University',
              );
            },
          ),
        ],
      ),
    );
  }
}

class _SignOutButton extends StatelessWidget {
  final WidgetRef ref;

  const _SignOutButton({required this.ref});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: () => _confirmLogout(context),
      icon: const Icon(Icons.logout, color: AppColors.error),
      label: const Text('Sign Out'),
      style: OutlinedButton.styleFrom(
        foregroundColor: AppColors.error,
        side: const BorderSide(color: AppColors.error),
      ),
    );
  }

  Future<void> _confirmLogout(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign Out'),
        content: const Text('Are you sure you want to sign out?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Sign Out',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(authProvider.notifier).logout();
      if (context.mounted) context.go('/login');
    }
  }
}

class _GuestLoginButton extends StatelessWidget {
  final WidgetRef ref;

  const _GuestLoginButton({required this.ref});

  @override
  Widget build(BuildContext context) {
    return GradientButton(
      label: 'Go back to Login',
      icon: Icons.login,
      onPressed: () async {
        await ref.read(authProvider.notifier).logout();
        if (!context.mounted) return;
        context.go('/login');
      },
    );
  }
}
