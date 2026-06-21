import 'package:flutter/material.dart';
import '../../config/app_colors.dart';
import '../../models/professor.dart';
import 'package:go_router/go_router.dart';
import '../../models/room.dart';
import '../../widgets/common/app_header.dart';
import '../../widgets/common/app_hover_card.dart';
import '../../widgets/common/detail_hero_card.dart';

class ProfessorDetailsScreen extends StatelessWidget {
  final Professor professor;

  const ProfessorDetailsScreen({super.key, required this.professor});

  String get _initials {
    final parts = professor.displayName
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  bool get _hasContactDetails =>
      (professor.nameAr.isNotEmpty && professor.nameAr != professor.nameEn) ||
      professor.email != null ||
      professor.department != null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const AppHeader(title: 'Professor Details', showBackButton: true),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DetailHeroCard(
                    title: professor.displayName,
                    subtitle: professor.department ?? 'Faculty Member',
                    initials: _initials,
                  ),
                  const SizedBox(height: 16),
                  if (_hasContactDetails) ...[
                    _buildContactCard(),
                  ],
                  if (_hasContactDetails && professor.roomNumber != null)
                    const SizedBox(height: 16),
                  if (professor.roomNumber != null) _buildOfficeCard(),
                  if (professor.officeHours != null) ...[
                    const SizedBox(height: 16),
                    _buildOfficeHoursCard(),
                  ],
                  const SizedBox(height: 24),
                  if (professor.roomNumber != null)
                    _buildNavigateButton(context),
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===== Contact info card =====
  Widget _buildContactCard() {
    final hasArabicName =
        professor.nameAr.isNotEmpty && professor.nameAr != professor.nameEn;
    return AppHoverCard(
      color: const Color(0xFFF4F9F5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.info_outline, color: AppColors.primary, size: 22),
              SizedBox(width: 8),
              Text(
                'Information',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (hasArabicName)
            _IconRow(
              icon: Icons.translate_outlined,
              label: 'Arabic Name',
              value: professor.nameAr,
            ),
          if (professor.email != null)
            _IconRow(
              icon: Icons.email_outlined,
              label: 'Email',
              value: professor.email!,
            ),
          if (professor.department != null)
            _IconRow(
              icon: Icons.business_outlined,
              label: 'Department',
              value: professor.department!,
            ),
        ],
      ),
    );
  }

  // ===== Office location card =====
  Widget _buildOfficeCard() {
    return AppHoverCard(
      color: const Color(0xFFFFFBF3),
      accent: AppColors.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.location_on_outlined,
                  color: AppColors.accent, size: 22),
              SizedBox(width: 8),
              Text(
                'Office Location',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _DetailRow(label: 'Office', value: professor.roomNumber ?? '-'),
          const SizedBox(height: 8),
          _DetailRow(
            label: 'Floor',
            value: professor.floor?.toString() ?? '-',
          ),
          const SizedBox(height: 8),
          const _DetailRow(label: 'Building', value: 'IT Building'),
        ],
      ),
    );
  }

  // ===== Office hours card =====
  Widget _buildOfficeHoursCard() {
    return AppHoverCard(
      color: const Color(0xFFF5F7FC),
      accent: AppColors.info,
      child: Row(
        children: [
          const Icon(Icons.access_time, color: AppColors.accent, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Office Hours',
                  style: TextStyle(
                    color: AppColors.textLight,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  professor.officeHours!,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNavigateButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: () {
          // Build a temporary Room representing the professor's office
          final officeRoom = Room(
            id: professor.officeRoomId ?? 0,
            name: 'Office ${professor.roomNumber}',
            roomNumber: professor.roomNumber,
            x: professor.x ?? 0,
            y: professor.y ?? 0,
            floor: professor.floor ?? 0,
            type: 'office',
          );
          context.push('/navigate', extra: officeRoom);
        },
        icon: const Icon(Icons.navigation),
        label: const Text(
          'Navigate to Office',
          style: TextStyle(fontSize: 16),
        ),
        style: ElevatedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 18),
        ),
      ),
    );
  }
}

// ===== Icon row helper =====
class _IconRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _IconRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, color: AppColors.textLight, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: AppColors.textLight,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ===== Detail row helper =====
class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        Text(
          value,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
