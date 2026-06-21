import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../config/app_colors.dart';
import '../../../config/app_constants.dart';
import '../../../config/floor_config.dart';
import '../../../models/room.dart';
import '../../../models/event.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/events_provider.dart';
import '../../../providers/rooms_provider.dart';
import '../../../services/api_service.dart';
import '../../../widgets/common/app_message.dart';
import '../../../widgets/common/app_card.dart';
import '../../../widgets/common/gradient_button.dart';
import '../../../widgets/common/inline_back_button.dart';
import '../../../widgets/common/page_intro_card.dart';

class CreateEventScreen extends ConsumerStatefulWidget {
  final Event? event;

  const CreateEventScreen({super.key, this.event});

  @override
  ConsumerState<CreateEventScreen> createState() => _CreateEventScreenState();
}

class _CreateEventScreenState extends ConsumerState<CreateEventScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _customLocationController = TextEditingController();

  DateTime? _selectedDate;
  TimeOfDay? _selectedTime;
  Room? _selectedRoom;
  String _targetAudience = 'all'; // students/employees/all

  bool _isSubmitting = false;

  bool get _isEditing => widget.event != null;

  @override
  void initState() {
    super.initState();
    final event = widget.event;
    if (event == null) return;

    _titleController.text = event.title;
    _descriptionController.text = event.description ?? '';
    _customLocationController.text = event.locationText ?? '';
    _selectedDate = DateTime.tryParse(event.date);

    final timeParts = event.time.split(':');
    final hour = timeParts.isNotEmpty ? int.tryParse(timeParts[0]) : null;
    final minute = timeParts.length > 1 ? int.tryParse(timeParts[1]) : null;
    if (hour != null && minute != null) {
      _selectedTime = TimeOfDay(hour: hour, minute: minute);
    }

    _targetAudience = switch (event.targetAudience) {
      EventAudience.students => 'students',
      EventAudience.employees => 'employees',
      EventAudience.all => 'all',
    };

    if (event.locationRoomId != null &&
        (event.locationText == null || event.locationText!.trim().isEmpty)) {
      _selectedRoom = Room(
        id: event.locationRoomId!,
        name: event.roomNumber ?? 'Room ${event.locationRoomId}',
        roomNumber: event.roomNumber,
        x: event.x ?? 0,
        y: event.y ?? 0,
        floor: event.floor ?? 0,
        type: 'room',
      );
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _customLocationController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: AppColors.white,
              onSurface: AppColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      if (!mounted) return;
      setState(() => _selectedDate = picked);
    }
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _selectedTime ?? TimeOfDay.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: const ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: AppColors.white,
              onSurface: AppColors.textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      if (!mounted) return;
      setState(() => _selectedTime = picked);
    }
  }

  Future<void> _pickRoom() async {
    final result = await showModalBottomSheet<Room>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => DraggableScrollableSheet(
        initialChildSize: 0.7,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (context, scrollController) =>
            _RoomPickerSheet(scrollController: scrollController),
      ),
    );

    if (!mounted) return;
    if (result != null) {
      setState(() {
        _selectedRoom = result;
        _customLocationController.clear();
      });
    }
  }

  void _clearSelectedRoom() {
    setState(() => _selectedRoom = null);
  }

  void _onCustomLocationChanged(String value) {
    if (value.trim().isNotEmpty && _selectedRoom != null) {
      setState(() => _selectedRoom = null);
    }
  }

  Future<void> _handleSubmit() async {
    if (!_formKey.currentState!.validate()) return;

    if (_selectedDate == null) {
      AppMessage.warning('Please pick an event date.');
      return;
    }
    if (_selectedTime == null) {
      AppMessage.warning('Please pick an event time.');
      return;
    }
    if (_selectedRoom == null &&
        _customLocationController.text.trim().isEmpty) {
      AppMessage.warning('Please provide an event location.');
      return;
    }

    final auth = ref.read(authProvider);
    if (auth.token == null) {
      AppMessage.warning('Please sign in before creating an event.');
      return;
    }
    final isAdmin = auth.user?.isAdmin ?? false;
    final manualLocation = _customLocationController.text.trim();

    setState(() => _isSubmitting = true);

    try {
      final api = ApiService();

      final dateStr =
          '${_selectedDate!.year.toString().padLeft(4, '0')}-${_selectedDate!.month.toString().padLeft(2, '0')}-${_selectedDate!.day.toString().padLeft(2, '0')}';
      final timeStr =
          '${_selectedTime!.hour.toString().padLeft(2, '0')}:${_selectedTime!.minute.toString().padLeft(2, '0')}';

      final result = await (_isEditing
              ? api.updateEvent(
                  token: auth.token!,
                  eventId: widget.event!.id,
                  title: _titleController.text.trim(),
                  description: _descriptionController.text.trim().isEmpty
                      ? null
                      : _descriptionController.text.trim(),
                  date: dateStr,
                  time: timeStr,
                  locationRoomId:
                      manualLocation.isEmpty ? _selectedRoom?.id : null,
                  locationText: manualLocation.isEmpty ? null : manualLocation,
                  targetAudience: _targetAudience,
                )
              : api.createEvent(
                  token: auth.token!,
                  title: _titleController.text.trim(),
                  description: _descriptionController.text.trim().isEmpty
                      ? null
                      : _descriptionController.text.trim(),
                  date: dateStr,
                  time: timeStr,
                  locationRoomId:
                      manualLocation.isEmpty ? _selectedRoom?.id : null,
                  locationText: manualLocation.isEmpty ? null : manualLocation,
                  targetAudience: _targetAudience,
                ))
          .timeout(const Duration(seconds: 15));

      if (!mounted) return;
      ref.invalidate(myEventsProvider);
      ref.invalidate(eventsProvider);
      ref.invalidate(pendingEventsProvider);
      ref.invalidate(eventsStatsProvider);

      context.pop();
      AppMessage.success(
        isAdmin
            ? (result['message'] as String? ??
                (_isEditing
                    ? 'Event updated successfully.'
                    : 'Event created successfully.'))
            : _isEditing
                ? 'Your changes were submitted for admin review.'
                : 'Your event was submitted and will be reviewed by an admin before publishing.',
      );
    } on TimeoutException {
      if (!mounted) return;
      AppMessage.error(
        'The request took too long. Please check your connection and try again.',
      );
    } catch (e) {
      if (!mounted) return;
      AppMessage.error(e.toString());
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppConstants.screenPadding,
            8,
            AppConstants.screenPadding,
            16,
          ),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: InlineBackButton(onPressed: () => context.pop()),
                ),
                const SizedBox(height: 6),
                PageIntroCard(
                  title: _isEditing ? 'Edit Event' : 'Create Event',
                  subtitle: _isEditing
                      ? 'Update the event details and save your changes.'
                      : 'Add the event details and submit them for review.',
                  icon: _isEditing
                      ? Icons.edit_calendar_outlined
                      : Icons.event_note_outlined,
                ),
                const SizedBox(height: AppConstants.sectionGap),
                AppCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      _buildTitleField(),
                      const SizedBox(height: AppConstants.sectionGap),
                      _buildDescriptionField(),
                      const SizedBox(height: AppConstants.sectionGap),
                      Row(
                        children: [
                          Expanded(child: _buildDateField()),
                          const SizedBox(width: AppConstants.sectionGap),
                          Expanded(child: _buildTimeField()),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: AppConstants.sectionGap),
                AppCard(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    children: [
                      _buildRoomField(),
                      const SizedBox(height: AppConstants.sectionGap),
                      _buildCustomLocationField(),
                    ],
                  ),
                ),
                const SizedBox(height: AppConstants.sectionGap),
                AppCard(
                  padding: const EdgeInsets.all(12),
                  child: _buildAudienceSelector(),
                ),
                const SizedBox(height: AppConstants.sectionGap),
                _buildSubmitButton(),
                const SizedBox(height: AppConstants.sectionGap),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTitleField() {
    return TextFormField(
      controller: _titleController,
      decoration: const InputDecoration(
        labelText: 'Event Title',
        hintText: 'e.g., AI Workshop',
        prefixIcon: Icon(Icons.title, color: AppColors.primary),
      ),
      validator: (v) {
        if (v == null || v.trim().length < 3) {
          return 'Title must be at least 3 characters';
        }
        return null;
      },
    );
  }

  Widget _buildDescriptionField() {
    return TextFormField(
      controller: _descriptionController,
      maxLines: 3,
      decoration: const InputDecoration(
        labelText: 'Description (optional)',
        hintText: 'Tell people what your event is about...',
        prefixIcon: Icon(Icons.description_outlined, color: AppColors.primary),
        alignLabelWithHint: true,
      ),
    );
  }

  Widget _buildDateField() {
    return InkWell(
      onTap: _pickDate,
      borderRadius: BorderRadius.circular(AppConstants.fieldRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: _fieldBoxDecoration(),
        child: Row(
          children: [
            const Icon(Icons.calendar_today,
                color: AppColors.primary, size: 18),
            const SizedBox(width: AppConstants.itemGap),
            Text(
              _selectedDate == null
                  ? 'Date'
                  : '${_selectedDate!.day}/${_selectedDate!.month}/${_selectedDate!.year}',
              style: TextStyle(
                color: _selectedDate == null
                    ? AppColors.textLight
                    : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTimeField() {
    return InkWell(
      onTap: _pickTime,
      borderRadius: BorderRadius.circular(AppConstants.fieldRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: _fieldBoxDecoration(),
        child: Row(
          children: [
            const Icon(Icons.access_time, color: AppColors.primary, size: 18),
            const SizedBox(width: AppConstants.itemGap),
            Text(
              _selectedTime == null ? 'Time' : _selectedTime!.format(context),
              style: TextStyle(
                color: _selectedTime == null
                    ? AppColors.textLight
                    : AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRoomField() {
    return InkWell(
      onTap: _pickRoom,
      borderRadius: BorderRadius.circular(AppConstants.fieldRadius),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: _fieldBoxDecoration(),
        child: Row(
          children: [
            const Icon(Icons.location_on_outlined,
                color: AppColors.primary, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _selectedRoom == null
                    ? 'Indoor location (optional)'
                    : '${_selectedRoom!.name} • Floor ${_selectedRoom!.floor}',
                style: TextStyle(
                  color: _selectedRoom == null
                      ? AppColors.textLight
                      : AppColors.textPrimary,
                ),
              ),
            ),
            if (_selectedRoom != null)
              IconButton(
                tooltip: 'Clear indoor location',
                onPressed: _clearSelectedRoom,
                icon: const Icon(Icons.close, color: AppColors.error),
              )
            else
              const Icon(Icons.chevron_right, color: AppColors.textLight),
          ],
        ),
      ),
    );
  }

  Widget _buildCustomLocationField() {
    return TextFormField(
      controller: _customLocationController,
      onChanged: _onCustomLocationChanged,
      maxLines: 2,
      decoration: const InputDecoration(
        labelText: 'Outdoor / manual location (optional)',
        hintText: 'e.g., Main Courtyard, Library Entrance',
        prefixIcon:
            Icon(Icons.edit_location_alt_outlined, color: AppColors.primary),
      ),
    );
  }

  Widget _buildAudienceSelector() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 8, bottom: 8),
          child: Text(
            'Who can see this event?',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        Row(
          children: [
            _audienceOption('all', 'Everyone', Icons.public),
            const SizedBox(width: 8),
            _audienceOption('students', 'Students', Icons.school_outlined),
            const SizedBox(width: 8),
            _audienceOption('employees', 'Employees', Icons.work_outline),
          ],
        ),
      ],
    );
  }

  Widget _audienceOption(String value, String label, IconData icon) {
    final isSelected = _targetAudience == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _targetAudience = value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? AppColors.primary.withValues(alpha: 0.15)
                : AppColors.cardBg,
            borderRadius: BorderRadius.circular(AppConstants.cardRadius),
            border: Border.all(
              color: isSelected ? AppColors.primary : Colors.transparent,
              width: 2,
            ),
          ),
          child: Column(
            children: [
              Icon(
                icon,
                color: isSelected ? AppColors.primary : AppColors.textLight,
                size: 22,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color:
                      isSelected ? AppColors.primary : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSubmitButton() {
    return GradientButton(
      label: _isEditing ? 'Save Changes' : 'Submit Event',
      loading: _isSubmitting,
      onPressed: _isSubmitting ? null : _handleSubmit,
    );
  }

  BoxDecoration _fieldBoxDecoration() => BoxDecoration(
        color: AppColors.searchBg,
        borderRadius: BorderRadius.circular(AppConstants.fieldRadius),
      );
}

// ============================================
// Room Picker Bottom Sheet
// ============================================
class _RoomPickerSheet extends ConsumerStatefulWidget {
  final ScrollController scrollController;

  const _RoomPickerSheet({required this.scrollController});

  @override
  ConsumerState<_RoomPickerSheet> createState() => _RoomPickerSheetState();
}

class _RoomPickerSheetState extends ConsumerState<_RoomPickerSheet> {
  int _selectedFloor = 0;

  @override
  Widget build(BuildContext context) {
    final roomsAsync = ref.watch(roomsByFloorProvider(_selectedFloor));

    return Column(
      children: [
        const SizedBox(height: 12),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Pick a Location',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: FloorConfigs.all.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final floor = FloorConfigs.all[i];
              final isSelected = floor.floor == _selectedFloor;
              return GestureDetector(
                onTap: () => setState(() => _selectedFloor = floor.floor),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: isSelected ? AppColors.primary : AppColors.cardBg,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isSelected ? AppColors.primary : AppColors.border,
                    ),
                  ),
                  child: Text(
                    'Floor ${floor.floor}',
                    style: TextStyle(
                      color: isSelected ? AppColors.white : AppColors.primary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: roomsAsync.when(
            loading: () => const Center(
              child: CircularProgressIndicator(color: AppColors.primary),
            ),
            error: (err, _) => Center(
              child: Text('Error: $err',
                  style: const TextStyle(color: AppColors.error)),
            ),
            data: (rooms) {
              // Filter out bathrooms - usually not used for events
              final eventRooms =
                  rooms.where((r) => r.type != 'bathroom').toList();

              return ListView.separated(
                controller: widget.scrollController,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: eventRooms.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final room = eventRooms[i];
                  return AppCard(
                    padding: EdgeInsets.zero,
                    radius: 18,
                    shadow: AppColors.e1,
                    onTap: () => Navigator.of(context).pop(room),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            AppColors.primary.withValues(alpha: 0.15),
                        child: Icon(
                          _getIconForType(room.type),
                          color: AppColors.primary,
                          size: 20,
                        ),
                      ),
                      title: Text(
                        room.name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(room.typeLabel),
                      trailing: const Icon(Icons.chevron_right,
                          color: AppColors.textLight),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  IconData _getIconForType(String type) {
    switch (type) {
      case 'office':
        return Icons.business_center;
      case 'lab':
        return Icons.computer_outlined;
      case 'classroom':
        return Icons.school;
      case 'bathroom':
        return Icons.wc;
      default:
        return Icons.meeting_room;
    }
  }
}
