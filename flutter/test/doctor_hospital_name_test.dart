import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/doctor/doctor_form_screen.dart';

class _Staff extends AuthNotifier {
  @override
  AuthState build() => const AuthState(isLoading: false, isAuthenticated: true,
      user: UserModel(id: 2, username: 'staff'));
}

void main() {
  testWidgets('doctor edit uses a hospital name without loading hospitals', (tester) async {
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.interceptors.clear();
    final calls = <RequestOptions>[];
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      calls.add(o);
      h.resolve(Response(requestOptions: o, data: {
        'id': 1, 'name': 'Doctor', 'hospital': 3, 'hospital_name': 'City Clinic',
        'specialization': 'General', 'is_active': true,
      }));
    }));
    addTearDown(() => ApiClient.instance.interceptors.clear());
    await tester.pumpWidget(ProviderScope(
      overrides: [authProvider.overrideWith(_Staff.new)],
      child: const MaterialApp(home: DoctorFormScreen(id: 1)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('City Clinic'), findsOneWidget);
    expect(find.text('Hospital / clinic name (optional)'), findsOneWidget);
    expect(find.text('Create new hospital'), findsNothing);
    expect(calls.any((c) => c.path.contains('hospitals')), isFalse);
    expect(tester.takeException(), isNull);
  });
}
