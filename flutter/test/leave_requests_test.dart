import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/screens/attendance/leave_requests_screen.dart';

void main() {
  setUp(() => ApiClient.instance.interceptors.clear());
  tearDown(() => ApiClient.instance.interceptors.clear());

  testWidgets('Supervisor can review team requests but not their own', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var status = 'pending';
    final calls = <String>[];
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          calls.add(options.path);
          if (options.method == 'POST') {
            expect(options.data['action'], 'approved');
            status = 'approved';
            handler.resolve(Response(requestOptions: options, data: {}));
          } else {
            handler.resolve(
              Response(
                requestOptions: options,
                data: [
                  {
                    'id': 10,
                    'staff': 1,
                    'staff_name': 'Supervisor',
                    'leave_date': '2026-12-04',
                    'reason': 'Own request',
                    'status': 'pending',
                    'remarks': '',
                  },
                  {
                    'id': 11,
                    'staff': 2,
                    'staff_name': 'Employee',
                    'leave_date': '2026-12-05',
                    'reason': 'Team request',
                    'status': status,
                    'remarks': '',
                  },
                ],
              ),
            );
          }
        },
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(home: LeaveRequestsScreen(userId: 1, canReview: true)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Approve'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(calls, contains('/leave-applications/11/action/'));
    expect(find.text('Approved'), findsWidgets);
    expect(find.text('Approve'), findsNothing);
  });

  testWidgets('Failed history load shows retry instead of empty history', (
    tester,
  ) async {
    var fail = true;
    ApiClient.instance.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          if (fail) {
            handler.reject(DioException(requestOptions: options));
          } else {
            handler.resolve(Response(requestOptions: options, data: []));
          }
        },
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(home: LeaveRequestsScreen(userId: 2, canReview: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('No leave requests yet.'), findsNothing);
    fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('No leave requests yet.'), findsOneWidget);
  });
}
