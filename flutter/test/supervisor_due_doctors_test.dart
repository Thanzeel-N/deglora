import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/doctor/overdue_doctors_screen.dart';

class _Auth extends AuthNotifier {
  _Auth(this.user);
  final UserModel user;
  @override
  AuthState build() => AuthState(user: user, isLoading: false, isAuthenticated: true);
}

void main() {
  setUp(() => ApiClient.instance.interceptors.clear());
  tearDown(() => ApiClient.instance.interceptors.clear());

  testWidgets('supervisor loads and refreshes personal dues without staff filters', (tester) async {
    final requests = <RequestOptions>[];
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      requests.add(o);
      h.resolve(Response(requestOptions: o, statusCode: 200, data: {
        'total_overdue': 1,
        'groups': {'never': [{'id': 3, 'name': 'My Doctor', 'visit_count': 0}]},
      }));
    }));
    await tester.pumpWidget(ProviderScope(overrides: [
      authProvider.overrideWith(() => _Auth(const UserModel(id: 7, username: 'supervisor', isSupervisor: true))),
    ], child: const MaterialApp(home: OverdueDoctorsScreen())));
    await tester.pumpAndSettle();
    expect(find.text('My Due Doctors'), findsOneWidget);
    expect(find.text('My Doctor'), findsOneWidget);
    expect(find.text('Filter by Staff Member'), findsNothing);
    expect(find.byType(DropdownButton<int?>), findsNothing);
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(requests.length, 2);
    for (final request in requests) {
      expect(request.path, '/overdue-doctors/');
      expect(request.queryParameters['staff_id'], 7);
    }
  });

  testWidgets('owner retains all-staff and individual staff filters', (tester) async {
    final dueQueries = <Map<String, dynamic>>[];
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      if (o.path == '/overdue-doctors/') dueQueries.add(Map.of(o.queryParameters));
      h.resolve(Response(requestOptions: o, statusCode: 200,
          data: o.path == '/overdue-doctors/'
              ? {'total_overdue': 0, 'groups': <String, dynamic>{}}
              : [{'id': 2, 'first_name': 'Farshad', 'last_name': '', 'username': 'staff'}]));
    }));
    await tester.pumpWidget(ProviderScope(overrides: [
      authProvider.overrideWith(() => _Auth(const UserModel(id: 1, username: 'owner', role: 'owner'))),
    ], child: const MaterialApp(home: OverdueDoctorsScreen())));
    await tester.pumpAndSettle();
    expect(find.text('Overdue Doctors'), findsOneWidget);
    expect(find.text('Filter by Staff Member'), findsOneWidget);
    expect(dueQueries.single.containsKey('staff_id'), false);
    await tester.tap(find.byType(DropdownButton<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Farshad').last);
    await tester.pumpAndSettle();
    expect(dueQueries.last['staff_id'], 2);
  });
}
