import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../config/app_colors.dart';
import '../../../models/event.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../services/api_service.dart';
import '../../../widgets/common/app_card.dart';
import '../../../widgets/common/app_message.dart';
import '../../../widgets/common/inline_back_button.dart';
import '../../../widgets/common/page_intro_card.dart';

class MyEventsScreen extends ConsumerWidget {
  const MyEventsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final eventsAsync = ref.watch(myEventsProvider);

    return Scaffold(
      backgroundColor: AppColors.background,
      floatingActionButton: Transform.translate(
        offset: const Offset(0, -12),
        child: SizedBox(
          height: 58,
          child: FloatingActionButton.extended(
            onPressed: () => context.push('/events/create'),
            backgroundColor: AppColors.primaryLight,
            foregroundColor: AppColors.primaryDark,
            hoverColor: AppColors.white,
            elevation: 5,
            hoverElevation: 8,
            extendedPadding: const EdgeInsets.symmetric(horizontal: 24),
            shape: const StadiumBorder(
              side: BorderSide(color: AppColors.white, width: 2),
            ),
            icon: const Icon(Icons.add, size: 25),
            label: const Text(
              'Create Event',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: InlineBackButton(onPressed: () => context.pop()),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: PageIntroCard(
                title: 'My Events',
                subtitle: 'Manage your events and follow their review status.',
                icon: Icons.event_note_outlined,
              ),
            ),
            Expanded(
              child: eventsAsync.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(color: AppColors.primary),
                ),
                error: (err, _) => _buildError(ref, err.toString()),
                data: (events) => _buildList(context, ref, events),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, WidgetRef ref, List<Event> events) {
    if (events.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.event_note, size: 72, color: AppColors.primaryLight),
            SizedBox(height: 16),
            Text(
              'No upcoming events',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            SizedBox(height: 8),
            Text(
              'Events you create will appear here.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () async => ref.invalidate(myEventsProvider),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 112),
        itemCount: events.length,
        separatorBuilder: (_, __) => const SizedBox(height: 14),
        itemBuilder: (context, i) => _MyEventCard(event: events[i], ref: ref),
      ),
    );
  }

  Widget _buildError(WidgetRef ref, String error) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 60, color: AppColors.error),
            const SizedBox(height: 16),
            const Text('Failed to load events'),
            const SizedBox(height: 8),
            Text(
              error,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => ref.invalidate(myEventsProvider),
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

class _MyEventCard extends StatelessWidget {
  final Event event;
  final WidgetRef ref;

  const _MyEventCard({required this.event, required this.ref});

  @override
  Widget build(BuildContext context) {
    final statusColor = _statusColor(event.status);
    return AppCard(
      padding: EdgeInsets.zero,
      color: Color.lerp(AppColors.white, statusColor, 0.055),
      border: Border.all(color: statusColor.withValues(alpha: 0.16)),
      shadow: AppColors.e2,
      hoverColor: statusColor.withValues(alpha: 0.10),
      onTap: () => context.push('/event', extra: event),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _buildStatusBadge(event.status),
                const Spacer(),
                IconButton.filledTonal(
                  tooltip: 'Edit event',
                  icon: const Icon(Icons.edit_outlined, size: 19),
                  color: AppColors.primary,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.primary.withValues(alpha: 0.10),
                  ),
                  onPressed: () async {
                    await context.push('/events/edit', extra: event);
                    ref.invalidate(myEventsProvider);
                  },
                ),
                const SizedBox(width: 4),
                IconButton.filledTonal(
                  tooltip: 'Delete event',
                  icon: const Icon(Icons.delete_outline, size: 19),
                  color: AppColors.error,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.error.withValues(alpha: 0.08),
                  ),
                  onPressed: () => _confirmDelete(context),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              event.title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 12),
            _EventMetaRow(
              icon: Icons.calendar_today_outlined,
              text: event.dateTimeDisplay,
            ),
            const SizedBox(height: 8),
            _EventMetaRow(
              icon: Icons.location_on_outlined,
              text: event.locationDisplay,
            ),
            if (event.adminNotes != null && event.adminNotes!.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: event.status == EventStatus.rejected
                      ? AppColors.error.withValues(alpha: 0.08)
                      : AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      event.status == EventStatus.rejected
                          ? Icons.warning_amber_outlined
                          : Icons.info_outline,
                      size: 16,
                      color: event.status == EventStatus.rejected
                          ? AppColors.error
                          : AppColors.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Admin: ${event.adminNotes}',
                        style: TextStyle(
                          fontSize: 12,
                          color: event.status == EventStatus.rejected
                              ? AppColors.error
                              : AppColors.primary,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Color _statusColor(EventStatus status) {
    switch (status) {
      case EventStatus.pending:
        return AppColors.warning;
      case EventStatus.approved:
        return AppColors.success;
      case EventStatus.rejected:
        return AppColors.error;
      case EventStatus.unknown:
        return AppColors.textLight;
    }
  }

  Widget _buildStatusBadge(EventStatus status) {
    final color = _statusColor(status);
    final (icon, label) = switch (status) {
      EventStatus.pending => (Icons.hourglass_empty, 'Pending'),
      EventStatus.approved => (Icons.check_circle_outline, 'Approved'),
      EventStatus.rejected => (Icons.cancel_outlined, 'Rejected'),
      EventStatus.unknown => (Icons.help_outline, 'Unknown'),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.w700,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Event'),
        content: Text('Are you sure you want to delete "${event.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return;

    final auth = ref.read(authProvider);
    if (auth.token == null) return;

    try {
      await ApiService().deleteEvent(auth.token!, event.id);
      if (!context.mounted) return;
      ref.invalidate(myEventsProvider);
      ref.invalidate(eventsProvider);
      AppMessage.success('Event deleted.');
    } catch (e) {
      if (!context.mounted) return;
      AppMessage.error('Failed to delete event: $e');
    }
  }
}

class _EventMetaRow extends StatelessWidget {
  final IconData icon;
  final String text;

  const _EventMetaRow({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: AppColors.primaryLight,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 15, color: AppColors.primary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}
