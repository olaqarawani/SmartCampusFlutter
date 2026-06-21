import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/event.dart';
import '../services/api_service.dart';
import 'auth_provider.dart';

// ============================================
// Public events (filtered by user type)
// ============================================
final eventsProvider = FutureProvider<List<Event>>((ref) async {
  final api = ApiService();
  final auth = ref.watch(authProvider);

  // Filter events based on user type
  String? target;
  if (auth.user != null) {
    final type = auth.user!.userType;
    if (type == 'student') target = 'students';
    if (type == 'employee') target = 'employees';
  }

  final events = await api.getEvents(target: target);
  return events.where((event) => event.isPubliclyVisible).toList();
});

// ============================================
// My events (current user's created events)
// ============================================
final myEventsProvider = FutureProvider<List<Event>>((ref) async {
  final api = ApiService();
  final auth = ref.watch(authProvider);

  if (auth.token == null) return [];
  final events = await api.getMyEvents(auth.token!);
  return events.where((event) => !event.hasEnded).toList();
});

// ============================================
// Pending events (admin only)
// ============================================
final pendingEventsProvider = FutureProvider<List<Event>>((ref) async {
  final api = ApiService();
  final auth = ref.watch(authProvider);

  if (auth.token == null || !(auth.user?.isAdmin ?? false)) {
    return [];
  }
  final events = await api.getPendingEvents(auth.token!);
  return events.where((event) => !event.hasEnded).toList();
});

// ============================================
// Event stats (admin only)
// ============================================
final eventsStatsProvider = FutureProvider<Map<String, int>>((ref) async {
  final api = ApiService();
  final auth = ref.watch(authProvider);

  if (auth.token == null || !(auth.user?.isAdmin ?? false)) {
    return {};
  }
  return api.getEventsStats(auth.token!);
});
