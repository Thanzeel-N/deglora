import 'dart:io';
import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/sample/sample_requests_screen.dart';
import 'package:fieldwork_app/screens/attendance/attendance_screen.dart';
import 'package:fieldwork_app/widgets/visit_log_modal.dart';

class _Owner extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 1, username: 'owner', role: 'owner'));
}

class _Staff extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 2, username: 'staff', role: 'staff'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <RequestOptions>[];
  var sampleRows = <Map<String, dynamic>>[];
  var failApproval = false;
  const preferred = {'id': 11, 'name': 'Preferred cream'};
  const other = {'id': 12, 'name': 'Other lotion'};
  final doctor = {
    'id': 7,
    'name': 'Doctor One',
    'preferred_products': [preferred]
  };

  setUpAll(() async {
    final fonts = Directory(
        '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts');
    for (final entry in {
      'Roboto': 'roboto-regular.ttf',
      'MaterialIcons': 'materialicons-regular.otf'
    }.entries) {
      final loader = FontLoader(entry.key);
      loader.addFont(File('${fonts.path}/${entry.value}')
          .readAsBytes()
          .then(ByteData.sublistView));
      await loader.load();
    }
  });
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({'user_data': '{"id":1}'});
    SharedPreferences.setMockInitialValues({});
    requests.clear();
    sampleRows = [];
    failApproval = false;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      requests.add(o);
      dynamic data = <dynamic>[];
      if (o.path == '/sample-requests/' &&
          o.queryParameters['request_type'] == 'owner_request') {
        data = List.of(sampleRows);
      }
      if (o.path == '/sample-requests/42/action/') {
        if (failApproval) {
          h.reject(DioException(requestOptions: o));
          return;
        }
        sampleRows = [
          {
            ...sampleRows.first,
            'status': 'approved',
            'quantity_given': o.data['quantity_given']
          }
        ];
        data = sampleRows.first;
      }
      if (o.path == '/doctors/') data = [doctor];
      if (o.path == '/doctors/7/') data = doctor;
      if (o.path == '/products/') {
        data = {
          'results': [preferred, other],
          'next': null
        };
      }
      if (o.path == '/attendance/') {
        data = {
          'records': [],
          'summary': {'present': 0, 'absent': 0, 'leaves': 1, 'total_hours': 0},
        };
      }
      h.resolve(Response(requestOptions: o, data: data, statusCode: 200));
    }));
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  Widget app(Widget child) => ProviderScope(
      overrides: [authProvider.overrideWith(_Owner.new)],
      child: MaterialApp(theme: AppTheme.light, home: child));
  void size(WidgetTester tester, double width) {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  for (final width in [390.0, 1100.0]) {
    testWidgets('Samples groups retain all workflows at $width',
        (tester) async {
      size(tester, width);
      final key = GlobalKey();
      await tester.pumpWidget(
          app(RepaintBoundary(key: key, child: const SampleRequestsScreen())));
      await tester.pumpAndSettle();
      expect(find.text('No requests to review'), findsOneWidget);
      expect(find.text('Staff Stock'), findsNothing);
      expect(find.text('All Given'), findsNothing);
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/test_artifacts/samples-${width.toInt()}.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
      expect(find.byKey(const ValueKey('sample-view-requests')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('sample-view-doctor_asked')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sample-view-doctor_asked')));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Generate Report'), findsOneWidget);
      expect(tester.getCenter(find.byTooltip('Filters')).dx,
          greaterThan(tester.getCenter(find.byTooltip('Generate Report')).dx));
      await tester.tap(find.byTooltip('Filters'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.byTooltip('Hide filters')).dx,
          greaterThan(tester.getCenter(find.byTooltip('Generate Report')).dx));
      await tester.tap(find.byKey(const ValueKey('samples-stock')));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('sample-view-inventory')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sample-view-summary')));
      await tester.pumpAndSettle();
      await tester
          .ensureVisible(find.byKey(const ValueKey('samples-distribution')));
      await tester.tap(find.byKey(const ValueKey('samples-distribution')));
      await tester.pumpAndSettle();
      expect(requests.any((r) => r.path == '/sample-inventory/all-given-logs/'),
          isTrue);
      expect(find.text('No samples given yet'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
      'Home visit allows preferred and catalogue products, cancellation preserves selection',
      (tester) async {
    size(tester, 700);
    await tester.pumpWidget(app(Builder(
        builder: (context) => Scaffold(
            body: TextButton(
                onPressed: () =>
                    showVisitLogModal(context, preloadedDoctorData: doctor),
                child: const Text('Log visit'))))));
    await tester.tap(find.text('Log visit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select products'));
    await tester.pumpAndSettle();
    expect(find.text('Preferred cream'), findsOneWidget);
    expect(find.text('Other lotion'), findsNothing);
    await tester.tap(find.text('Preferred cream'));
    await tester.tap(find.text('All products'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Other lotion'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply (2)'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Preferred cream'), findsOneWidget);
    expect(find.widgetWithText(InputChip, 'Other lotion'), findsOneWidget);
    await tester.tap(find.text('Edit selected products (2)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Preferred cream').last);
    await tester.tap(find.byTooltip('Cancel product selection'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(InputChip, 'Preferred cream'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Owner edits request quantity, validates and retries approval',
      (tester) async {
    size(tester, 390);
    sampleRows = [
      {
        'id': 42,
        'staff_name': 'Asha',
        'product_name': 'Cream',
        'quantity_requested': 10,
        'status': 'pending',
        'request_type': 'owner_request'
      }
    ];
    final previewKey = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
        key: previewKey, child: app(const SampleRequestsScreen())));
    Future<void> capture(String name) async {
      await tester.runAsync(() async {
        final boundary = previewKey.currentContext!.findRenderObject()
            as RenderRepaintBoundary;
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('build/test_artifacts/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      });
    }

    await tester.pumpAndSettle();
    expect(find.text('Asha'), findsOneWidget);
    await capture('sample-request-list');
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await capture('sample-approval-popup');
    final count = find.byKey(const ValueKey('approval-quantity'));
    await tester.enterText(count, '0');
    await tester.tap(find.text('Confirm approval'));
    await tester.pumpAndSettle();
    expect(
        find.text('Enter a whole number greater than zero.'), findsOneWidget);
    expect(requests.where((r) => r.method == 'POST'), isEmpty);
    await tester.enterText(count, '7');
    failApproval = true;
    await tester.tap(find.text('Confirm approval'));
    await tester.pumpAndSettle();
    expect(find.text('Could not save this request. Please try again.'),
        findsOneWidget);
    expect(tester.widget<TextField>(count).controller!.text, '7');
    failApproval = false;
    await tester.tap(find.text('Confirm approval'));
    await tester.pumpAndSettle();
    expect(requests.lastWhere((r) => r.method == 'POST').data['quantity_given'],
        7);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('7 units issued'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Sample filter selections survive hiding and reopening',
      (tester) async {
    size(tester, 700);
    await tester.pumpWidget(app(const SampleRequestsScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, 'Approved'));
    await tester.pumpAndSettle();
    expect(
        requests
            .lastWhere((r) =>
                r.path == '/sample-requests/' &&
                r.queryParameters['request_type'] == 'owner_request')
            .queryParameters['status'],
        'approved');
    await tester.tap(find.byTooltip('Hide filters'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ChoiceChip, 'Approved'), findsNothing);
    await tester.tap(find.byTooltip('Filters'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Approved'))
            .selected,
        isTrue);
  });

  testWidgets('Monthly attendance displays backend leaves total immediately',
      (tester) async {
    size(tester, 700);
    await tester.pumpWidget(app(const AttendanceScreen(staffId: 2)));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Filters'), findsNothing);
    expect(find.text('Half Day'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    final leave = find.byWidgetPredicate((w) =>
        w is Tooltip && (w.message ?? '').contains('approved future dates'));
    expect(leave, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Owner daily attendance keeps search and date filter visible directly',
      (tester) async {
    size(tester, 900);
    await tester.pumpWidget(app(const AttendanceScreen()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Filters'), findsNothing);
    expect(find.widgetWithText(TextFormField, 'Search staff...'),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Staff doctor demand shows Give Sample or prefills Request Stock First',
      (tester) async {
    size(tester, 390);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('dexterous.com/flutter/local_notifications'),
            (_) async => null);
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      dynamic data = <dynamic>[];
      if (o.path == '/sample-requests/' &&
          o.queryParameters['request_type'] == 'doctor_asked') {
        data = [
          {
            'id': 101,
            'product': 11,
            'product_name': 'Preferred cream',
            'doctor_name': 'Priya Sharma',
            'hospital_name': 'Care Clinic',
            'quantity_requested': 4,
            'status': 'pending',
          },
          {
            'id': 102,
            'product': 12,
            'product_name': 'Other lotion',
            'doctor_name': 'Arjun Rao',
            'hospital_name': 'Skin Studio',
            'quantity_requested': 6,
            'status': 'pending',
          },
        ];
      } else if (o.path == '/sample-inventory/') {
        data = [
          {'product': 11, 'product_name': 'Preferred cream', 'quantity': 12},
          {'product': 12, 'product_name': 'Other lotion', 'quantity': 2},
        ];
      } else if (o.path == '/sample-requests/weekly-draft/') {
        data = {
          'sample_request_day': 'Monday',
          'submitted_this_period': false,
          'items': [
            {
              'product_id': 12,
              'product_name': 'Other lotion',
              'quantity_requested': 4
            }
          ],
        };
      } else if (o.path == '/products/') {
        data = {
          'results': [preferred, other],
          'next': null
        };
      }
      h.resolve(Response(requestOptions: o, data: data, statusCode: 200));
    }));
    final key = GlobalKey();
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(_Staff.new)],
        child: MaterialApp(
            theme: AppTheme.light,
            home: RepaintBoundary(
                key: key, child: const SampleRequestsScreen()))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('samples-requests')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sample-view-doctor_asked')));
    await tester.pumpAndSettle();
    expect(find.text('Give Sample'), findsOneWidget);
    expect(find.text('Request Stock First'), findsOneWidget);
    await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/test_artifacts/staff-doctor-demand.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
    await tester.tap(find.text('Request Stock First'));
    await tester.pumpAndSettle();
    expect(find.text('Request from Owner'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('Request (1)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
