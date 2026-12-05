import 'package:fieldwork_app/screens/expense/expense_claim_detail_screen.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/product/product_form_screen.dart';
import 'package:fieldwork_app/screens/auth/login_screen.dart';
import 'package:fieldwork_app/screens/reports/reports_screen.dart';
import 'package:fieldwork_app/widgets/app_button.dart';
import 'package:fieldwork_app/widgets/app_input.dart';
import 'package:fieldwork_app/widgets/app_page_content.dart';

class _OwnerAuth extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
        isLoading: false,
        isAuthenticated: true,
        user: UserModel(id: 1, username: 'owner', role: 'owner'),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Use Flutter's bundled fonts for readable review images without network
    // downloads or machine-specific paths. flutter_tester lives in engine/<os>.
    final artifacts = File(Platform.resolvedExecutable).parent.parent.parent;
    final fonts = Directory('${artifacts.path}/material_fonts');
    for (final entry in {
      'Roboto': ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf'],
      'MaterialIcons': ['materialicons-regular.otf'],
    }.entries) {
      final loader = FontLoader(entry.key);
      for (final name in entry.value) {
        loader.addFont(File('${fonts.path}/$name').readAsBytes().then(
              (bytes) => ByteData.sublistView(bytes),
            ));
      }
      await loader.load();
    }
  });
  setUp(() {
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(
      onRequest: (options, handler) => handler.resolve(
        Response(requestOptions: options, data: []),
      ),
    ));
  });
  tearDown(() => ApiClient.instance.interceptors.clear());

  void viewport(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Widget app(Widget child, {double scale = 1}) => ProviderScope(
        overrides: [authProvider.overrideWith(_OwnerAuth.new)],
        child: MaterialApp(
          theme: AppTheme.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: child,
        ),
      );

  // Keep review images as build artifacts, not platform-dependent golden files.
  Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('build/test_artifacts/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  for (final size in [
    const Size(375, 812),
    const Size(1440, 900),
    const Size(812, 375)
  ]) {
    testWidgets('branded login fits $size', (tester) async {
      viewport(tester, size);
      final key = GlobalKey();
      await tester.pumpWidget(app(
        RepaintBoundary(key: key, child: const LoginScreen()),
      ));
      await tester.runAsync(() => precacheImage(
          const AssetImage(AppConfig.logoAsset), key.currentContext!));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'branded-login-${size.width.toInt()}');
    });
  }

  testWidgets('shared controls wrap large text and loading blocks repeat taps',
      (tester) async {
    viewport(tester, const Size(320, 800));
    var taps = 0;
    var busy = false;
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    final formKey = GlobalKey<FormState>();
    final captureKey = GlobalKey();
    await tester.pumpWidget(app(
      RepaintBoundary(
          key: captureKey,
          child: Scaffold(
            appBar: AppBar(title: const Text('Shared controls')),
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Form(
                  key: formKey,
                  child: Column(children: [
                    AppInput(
                      controller: controller,
                      label: 'Staff name',
                      hint: 'Enter a name',
                      validator: (_) =>
                          'Enter the staff member’s full name before saving.',
                    ),
                    StatefulBuilder(
                        builder: (context, setState) => AppButton(
                              label:
                                  'Save changes and grant field-work history access',
                              icon: Icons.save_outlined,
                              isLoading: busy,
                              onPressed: () {
                                taps++;
                                setState(() => busy = true);
                              },
                            )),
                    const SizedBox(height: 12),
                    OutlinedButton(
                        onPressed: () {}, child: const Text('Cancel changes')),
                  ])),
            ),
          )),
      scale: 1.6,
    ));
    formKey.currentState!.validate();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final button = find.byType(ElevatedButton);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
    await capture(tester, captureKey, 'shared_controls_large_text');
    await tester.tap(button);
    await tester.pump();
    expect(tester.widget<ElevatedButton>(button).onPressed, isNull);
    await tester.tap(button);
    expect(taps, 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final size in [const Size(360, 900), const Size(959, 900)]) {
    testWidgets('claim details fit ${size.width}px and preserve descriptions',
        (tester) async {
      viewport(tester, size);
      final key = GlobalKey();
      await tester.pumpWidget(app(RepaintBoundary(
          key: key,
          child: const ExpenseClaimDetailScreen(claim: {
            'id': 1,
            'staff_name': 'Arjun Mehta',
            'date': '2026-12-03',
            'status': 'pending',
            'total_amount': '160.00',
            'remarks': 'Demo expense claim',
            'items': [
              {
                'category_name': 'Local Travel',
                'quantity': '20.00',
                'calculated_amount': '160.00',
                'description': 'Local travel between clinics',
                'receipt_image': '/media/receipt.jpg'
              }
            ],
          }))));
      await tester.pumpAndSettle();
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('Quantity: 20'), findsOneWidget);
      expect(find.text('View receipt'), findsOneWidget);
      expect(find.text('Local travel between clinics'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'claim_${size.width.toInt()}');
    });
  }

  for (final size in [const Size(360, 900), const Size(1440, 1000)]) {
    testWidgets('reports filters and actions fit at ${size.width}px',
        (tester) async {
      viewport(tester, size);
      final key = GlobalKey();
      await tester.pumpWidget(app(
        RepaintBoundary(key: key, child: const ReportsScreen()),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await capture(tester, key, 'reports_${size.width.toInt()}');
      final samplesCard = find.ancestor(
          of: find.text('Samples Report'),
          matching: find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_ReportCard'));
      await tester.scrollUntilVisible(find.text('Samples Report'), 250,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(
          find.descendant(of: samplesCard, matching: find.byTooltip('Filters')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.descendant(of: samplesCard, matching: find.text('Download PDF')),
          250,
          scrollable: find.byType(Scrollable).first);
      expect(
          tester
              .getSize(find.descendant(
                  of: samplesCard,
                  matching: find.widgetWithText(FilledButton, 'Download PDF')))
              .height,
          greaterThanOrEqualTo(48));
      final statusFinder =
          find.descendant(of: samplesCard, matching: find.text('All Statuses'));
      await tester.scrollUntilVisible(statusFinder, 250,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(statusFinder);
      await tester.pumpAndSettle();
      await tester.tap(statusFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pending').last);
      await tester.pumpAndSettle();
      expect(
          find.descendant(of: samplesCard, matching: find.text('Pending')),
          findsOneWidget);

      final expensesCard = find.ancestor(
          of: find.text('Expenses'),
          matching: find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_ReportCard'));
      await tester.scrollUntilVisible(find.text('Expenses'), -250,
          scrollable: find.byType(Scrollable).first);
      final expensesFilter =
          find.descendant(of: expensesCard, matching: find.byTooltip('Filters'));
      await tester.ensureVisible(expensesFilter);
      await tester.pumpAndSettle();
      await tester.tap(expensesFilter);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
          find.text('Download Staff Slips (ZIP)'), 200,
          scrollable: find.byType(Scrollable).first);
      expect(
          tester
              .getSize(find.widgetWithText(
                  OutlinedButton, 'Download Staff Slips (ZIP)'))
              .height,
          greaterThanOrEqualTo(48));
      expect(
          tester
              .getSize(find.descendant(
                  of: expensesCard,
                  matching: find.widgetWithText(FilledButton, 'Download PDF')))
              .height,
          greaterThanOrEqualTo(48));
      await capture(tester, key, 'reports_expanded_${size.width.toInt()}');
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('product form uses a readable width at ${size.width}px',
        (tester) async {
      viewport(tester, size);
      await tester.pumpWidget(app(const ProductFormScreen()));
      await tester.pumpAndSettle();
      final form = tester.getRect(find.byType(Form));
      expect(form.width, lessThanOrEqualTo(800));
      expect(form.center.dx, closeTo(size.width / 2, 1));
      expect(find.byType(AppPageContent), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Create Product'), 250,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Create Product'));
      await tester.pumpAndSettle();
      // Validation stays local; the new button must still use the existing form.
      expect(find.byType(ProductFormScreen), findsOneWidget);
      expect(find.byType(AppButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
