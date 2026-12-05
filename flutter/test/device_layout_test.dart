import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/screens/doctor/doctor_list_screen.dart';
import 'package:fieldwork_app/screens/product/product_list_screen.dart';
import 'package:fieldwork_app/screens/salary/salary_screen.dart';
import 'package:fieldwork_app/screens/attendance/attendance_screen.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/attendance/leave_requests_screen.dart';
import 'package:fieldwork_app/screens/expense/expense_list_screen.dart';
import 'package:fieldwork_app/screens/sample/sample_requests_screen.dart';

class _Owner extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: UserModel(id: 1, username: 'owner', role: 'owner'),
      );
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'user_data': '{"id":1}'});
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (o, h) {
          dynamic data = [];
          if (o.path == '/attendance/') data = {'records': [], 'summary': {}};
          if (o.path == '/expense-summary/')
            data = {'approved': 123456.78, 'pending': 987654.32, 'rejected': 0};
          if (o.path == '/expense-claims/')
            data = [
              {
                'id': 1,
                'status': 'pending',
                'date': '2026-12-04',
                'total_amount': '987654.32',
                'staff_name': 'Employee with a long name',
                'remarks': 'Travel and accommodation',
                'items': [],
              },
            ];
          if (o.path == '/leave-applications/')
            data = [
              {
                'id': 2,
                'staff': 2,
                'staff_name': 'Employee with a long name',
                'status': 'pending',
                'leave_date': '2026-12-04',
                'reason': 'Family event and travel',
                'remarks': '',
              },
            ];
          h.resolve(Response(requestOptions: o, data: data, statusCode: 200));
        },
      ),
    );
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  for (final size in [
    const Size(320, 740),
    const Size(844, 390),
    const Size(768, 1024),
  ]) {
    for (final name in [
      'expenses',
      'samples',
      'leave',
      'doctors',
      'products',
      'salary',
      'attendance'
    ]) {
      testWidgets(
        '$name fits $size with large text',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final Widget screen = switch (name) {
            'expenses' => const ExpenseListScreen(),
            'samples' => const SampleRequestsScreen(),
            'doctors' => const DoctorListScreen(),
            'products' => const ProductListScreen(),
            'salary' => const SalaryScreen(staffId: 2),
            'attendance' => const AttendanceScreen(staffId: 2),
            _ => const LeaveRequestsScreen(userId: 1, canReview: true),
          };
          await tester.pumpWidget(
            ProviderScope(
              overrides: [authProvider.overrideWith(_Owner.new)],
              child: MaterialApp(
                theme: AppTheme.light,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: const TextScaler.linear(1.6),
                    padding: const EdgeInsets.only(bottom: 34),
                  ),
                  child: child!,
                ),
                home: screen,
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (name == 'attendance') {
            expect(find.byTooltip('Filters'), findsNothing);
            expect(find.text('Half Day'), findsOneWidget);
          } else {
            await tester.tap(find.byTooltip('Filters'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
          }
        },
        variant: TargetPlatformVariant({
          TargetPlatform.android,
          TargetPlatform.iOS,
        }),
      );
    }
  }
}
