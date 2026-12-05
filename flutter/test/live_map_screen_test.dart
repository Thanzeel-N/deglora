import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/screens/map/live_map_screen.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues(
      {'user_data': jsonEncode({'id': 2, 'role': 'owner'})},
    );
    ApiClient.instance.interceptors.clear();
  });

  tearDown(() => ApiClient.instance.interceptors.clear());

  Future<void> pumpLiveMap(
      WidgetTester tester, List<Map<String, dynamic>> payload) async {
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path == '/live-locations/') {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: payload));
      } else {
        h.resolve(Response(requestOptions: o, statusCode: 200, data: const {}));
      }
    }));

    await tester.pumpWidget(const MaterialApp(home: LiveMapScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump();
  }

  testWidgets('keeps punched-out pins visible when all staff have exited',
      (tester) async {
    final prevDay = DateTime.now().subtract(const Duration(days: 2));
    final sameDay = DateTime.now().subtract(const Duration(minutes: 15));

    await pumpLiveMap(tester, [
      {
        'staff_id': 3,
        'staff_name': 'Demo Supervisor',
        'latitude': '10.9558816',
        'longitude': '75.9538988',
        'timestamp': prevDay.toUtc().toIso8601String(),
        'visits_today': 2,
        'is_active': false,
        'device_brand': '',
        'device_model': '',
        'battery_level': 64,
        'activity_type': 'idle',
      },
      {
        'staff_id': 4,
        'staff_name': 'Arjun Mehta',
        'latitude': '11.0123000',
        'longitude': '76.0456000',
        'timestamp': sameDay.toUtc().toIso8601String(),
        'visits_today': 4,
        'is_active': false,
        'device_brand': '',
        'device_model': '',
        'battery_level': 82,
        'activity_type': 'idle',
      },
    ]);

    expect(find.byType(FlutterMap), findsOneWidget);
    expect(find.text('Last Out Locations'), findsOneWidget);
    expect(find.text('0 Active / 2 Out'), findsOneWidget);
    expect(find.text('OUT'), findsNWidgets(2));
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('Arjun'), findsOneWidget);

    await tester.tap(find.text('OUT').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Demo Supervisor'), findsOneWidget);
    expect(find.text('Punched Out'), findsAtLeastNWidgets(1));
    final expectedPrev = DateFormat('dd MMM, HH:mm').format(prevDay.toLocal());
    expect(find.text('Punched out: $expectedPrev'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('shows live tracking count when mixed active and exited staff',
      (tester) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await pumpLiveMap(tester, [
      {
        'staff_id': 3,
        'staff_name': 'Demo Supervisor',
        'latitude': '10.9558816',
        'longitude': '75.9538988',
        'timestamp': now,
        'visits_today': 1,
        'is_active': true,
        'activity_type': 'walk',
      },
      {
        'staff_id': 4,
        'staff_name': 'Arjun Mehta',
        'latitude': '11.0123000',
        'longitude': '76.0456000',
        'timestamp': now,
        'visits_today': 2,
        'is_active': false,
        'activity_type': 'idle',
      },
    ]);

    expect(find.text('Live Tracking'), findsOneWidget);
    expect(find.text('1 Active / 2 Total'), findsOneWidget);
    expect(find.text('OUT'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('shows empty state only when no valid locations exist',
      (tester) async {
    await pumpLiveMap(tester, const []);
    expect(find.text('No Staff Activity'), findsOneWidget);
    expect(find.text('Refresh'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
}
