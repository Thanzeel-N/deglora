import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/widgets/visit_products_picker.dart';

void main() {
  testWidgets('multi-selection survives search and source changes; Cancel preserves input', (tester) async {
    final original = <Map<String, dynamic>>[{'id': 1, 'name': 'Doctor product'}];
    List<Map<String, dynamic>>? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () async {
        result = await pickVisitProducts(context,
          preferred: original,
          catalog: [original.first, {'id': 2, 'name': 'Catalogue product'}], selected: original);
      }, child: const Text('Open')),
    ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Doctor product'), findsOneWidget);
    expect(find.text('Catalogue product'), findsNothing);
    await tester.tap(find.text('All products'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Catalogue');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Catalogue product'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply (2)'));
    await tester.pumpAndSettle();
    expect(result!.map((p) => p['id']), [1, 2]);
    expect(original.length, 1);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Doctor product'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(original.single['id'], 1);
  });

  testWidgets('small landscape with keyboard keeps search and Apply usable', (tester) async {
    tester.view.physicalSize = const Size(812, 375);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () => pickVisitProducts(context,
        preferred: [], catalog: [{'id': 1, 'name': 'Product'}], selected: []),
        child: const Text('Open')),
    ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Product');
    await tester.pumpAndSettle();
    expect(find.text('Apply (0)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
