import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/widgets/confirm_removal.dart';

void main() {
  for (final action in ['Cancel', 'Delete', 'outside', 'back']) {
    testWidgets('$action authorizes deletion only for Delete', (tester) async {
      bool? result;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
        return Scaffold(
            body: TextButton(
          onPressed: () async {
            result = await confirmRemoval(context,
                title: 'Delete item?',
                message: 'This cannot be undone.',
                actionLabel: 'Delete');
          },
          child: const Text('Open'),
        ));
      })));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      if (action == 'outside') {
        await tester.tapAt(const Offset(5, 5));
      } else if (action == 'back') {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text(action));
      }
      await tester.pumpAndSettle();
      expect(result, action == 'Delete');
      expect(find.byType(AlertDialog), findsNothing);
    });
  }

  testWidgets('repeated requests show one dialog and allow retry after cancel',
      (tester) async {
    late BuildContext origin;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      origin = context;
      return const Scaffold();
    })));
    final first =
        confirmRemoval(origin, title: 'Delete?', message: 'Permanent.');
    expect(
        await confirmRemoval(origin, title: 'Duplicate', message: 'Permanent.'),
        isFalse);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await first, isFalse);
    final retry = confirmRemoval(origin, title: 'Retry', message: 'Permanent.');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(await retry, isTrue);
  });
}
