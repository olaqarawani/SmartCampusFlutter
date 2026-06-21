import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/config/campus_buildings.dart';
import 'package:smart_campus_app/models/event.dart';

void main() {
  Event event({
    EventStatus status = EventStatus.approved,
    bool isActive = true,
    int? roomId = 1,
    String? roomNumber = '101',
    int? floor = 0,
    double? x = 10,
    double? y = 20,
    String date = '2099-06-15',
    String time = '10:00',
  }) {
    return Event(
      id: 1,
      title: 'Test event',
      date: date,
      time: time,
      isActive: isActive,
      status: status,
      locationRoomId: roomId,
      roomNumber: roomNumber,
      floor: floor,
      x: x,
      y: y,
    );
  }

  test('only approved active events are publicly visible', () {
    expect(event().isPubliclyVisible, isTrue);
    expect(event(status: EventStatus.pending).isPubliclyVisible, isFalse);
    expect(event(status: EventStatus.rejected).isPubliclyVisible, isFalse);
    expect(event(isActive: false).isPubliclyVisible, isFalse);
  });

  test('directions require approval and complete indoor coordinates', () {
    expect(event().canNavigate, isTrue);
    expect(event(status: EventStatus.pending).canNavigate, isFalse);
    expect(event(roomId: null).canNavigate, isFalse);
    expect(event(roomNumber: null).canNavigate, isFalse);
    expect(event(floor: null).canNavigate, isFalse);
    expect(event(x: null).canNavigate, isFalse);
    expect(event(y: null).canNavigate, isFalse);
  });

  test('events expire as soon as their scheduled time has passed', () {
    final expired = event(date: '2026-06-20', time: '09:30');
    final upcoming = event(date: '2026-06-20', time: '10:30');
    final definitelyExpired = event(date: '2000-01-01', time: '00:00');
    final now = DateTime(2026, 6, 20, 10);

    expect(expired.hasEndedAt(now), isTrue);
    expect(upcoming.hasEndedAt(now), isFalse);
    expect(definitelyExpired.isPubliclyVisible, isFalse);
    expect(definitelyExpired.canNavigate, isFalse);
  });

  test('manual campus location names resolve to outdoor map markers', () {
    expect(CampusBuildings.findByText('Najad Zani')?.id, 'najjad_zani');
    expect(CampusBuildings.findByText('Masri Building')?.id, 'masri');
    expect(CampusBuildings.findByText('Unknown custom place'), isNull);
  });
}
