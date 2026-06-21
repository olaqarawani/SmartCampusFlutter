import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_campus_app/models/room.dart';
import 'package:smart_campus_app/screens/navigation/navigation_screen.dart';

void main() {
  Room destination() => Room(
        id: 1,
        name: 'Test Room',
        roomNumber: '101',
        x: 100,
        y: 100,
        floor: 0,
        type: 'classroom',
      );

  testWidgets('leaving navigation screen does not read ref after dispose',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: NavigationScreen(destination: destination()),
        ),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: SizedBox.shrink()),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('back button leaves navigation screen without provider errors',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        NavigationScreen(destination: destination()),
                  ),
                ),
                child: const Text('Open navigation'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open navigation'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Open navigation'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
