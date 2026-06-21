import 'package:flutter/material.dart';
import '../../config/app_colors.dart';
import '../../models/room.dart';
import 'package:go_router/go_router.dart';
import '../../widgets/common/app_header.dart';
import '../../widgets/common/app_hover_card.dart';
import '../../widgets/common/detail_hero_card.dart';

class RoomDetailsScreen extends StatelessWidget {
  final Room room;

  const RoomDetailsScreen({super.key, required this.room});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: const AppHeader(title: 'Room Details', showBackButton: true),
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DetailHeroCard(
                    title: room.name,
                    subtitle: room.typeLabel,
                    icon: Icons.school_outlined,
                  ),
                  const SizedBox(height: 16),
                  _buildInfoCard(),
                  const SizedBox(height: 16),
                  _buildLocationCard(),
                  if (room.description != null &&
                      room.description!.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    _buildDescriptionCard(),
                  ],
                  const SizedBox(height: 24),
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

  // ===== Quick info card =====
  Widget _buildInfoCard() {
    return AppHoverCard(
      color: const Color(0xFFF4F9F5),
      child: Row(
        children: [
          Expanded(
            child: _InfoItem(
              icon: Icons.category_outlined,
              label: 'Type',
              value: room.typeLabel,
            ),
          ),
          Container(
            width: 1,
            height: 40,
            color: AppColors.border,
          ),
          Expanded(
            child: _InfoItem(
              icon: Icons.layers_outlined,
              label: 'Floor',
              value: room.floor.toString(),
            ),
          ),
          if (room.roomNumber != null) ...[
            Container(
              width: 1,
              height: 40,
              color: AppColors.border,
            ),
            Expanded(
              child: _InfoItem(
                icon: Icons.door_front_door_outlined,
                label: 'Number',
                value: room.roomNumber!,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ===== Location coordinates card =====
  Widget _buildLocationCard() {
    return AppHoverCard(
      color: const Color(0xFFF5F7FC),
      accent: AppColors.info,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(
                Icons.location_on_outlined,
                color: AppColors.primary,
                size: 22,
              ),
              SizedBox(width: 8),
              Text(
                'Location',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const _DetailRow(label: 'Building', value: 'IT Building'),
          const SizedBox(height: 8),
          _DetailRow(label: 'Floor', value: room.floor.toString()),
          const SizedBox(height: 8),
          _DetailRow(
            label: 'Coordinates',
            value:
                '(${room.x.toStringAsFixed(1)}, ${room.y.toStringAsFixed(1)})',
          ),
        ],
      ),
    );
  }

  // ===== Description card (if available) =====
  Widget _buildDescriptionCard() {
    return AppHoverCard(
      color: const Color(0xFFFFFBF3),
      accent: AppColors.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.info_outline, color: AppColors.primary, size: 22),
              SizedBox(width: 8),
              Text(
                'Description',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            room.description!,
            style: const TextStyle(
              color: AppColors.textSecondary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  // ===== Big navigate button =====
  Widget _buildNavigateButton(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: () => context.push('/navigate', extra: room),
        icon: const Icon(Icons.navigation),
        label: const Text(
          'Get Directions',
          style: TextStyle(fontSize: 16),
        ),
        style: ElevatedButton.styleFrom(
          padding: const EdgeInsets.symmetric(vertical: 18),
        ),
      ),
    );
  }
}

// ===== Reusable info item =====
class _InfoItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const _InfoItem({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Icon(icon, color: AppColors.primary, size: 22),
        const SizedBox(height: 6),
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
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      ],
    );
  }
}

// ===== Reusable label/value row =====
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
