import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/widgets/timeline_activity_card.dart';

void main() {
  testWidgets('activity delegates focus to the existing route map', (tester) async {
    var focused = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
      width: 320,
      child: TimelineActivityCard(entry: {
        'type': 'tracking_gap', 'duration_seconds': 600,
        'time': '2026-10-25T04:00:00Z', 'end_time': '2026-10-25T04:10:00Z',
        'latitude': '10.0', 'longitude': '76.0',
      }, onLocate: () => focused++),
    ))));
    await tester.tap(find.text('View location on map'));
    await tester.pump();
    expect(focused, 1);
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('unknown location cannot request map focus', (tester) async {
    var focused = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: TimelineActivityCard(
      entry: {'type': 'tracking_gap', 'duration_seconds': 600},
      isLast: true, onLocate: () => focused++,
    ))));
    await tester.tap(find.text('Location unavailable'));
    expect(focused, 0);
    expect(tester.takeException(), isNull);
  });
}
