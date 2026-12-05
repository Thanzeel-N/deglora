import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/screens/expense/expense_claim_detail_screen.dart';
import 'package:fieldwork_app/utils/expense_notes.dart';

void main() {
  test('reports retain both item descriptions and claim notes', () {
    expect(expenseNotes('Bus fare', 'Clinic visit'),
        'Bus fare\nClaim note: Clinic visit');
    expect(expenseNotes('', 'Clinic visit'), 'Claim note: Clinic visit');
    expect(expenseNotes(null, null), '');
  });
  for (final size in [const Size(375, 812), const Size(812, 375)]) {
    testWidgets('expense details wrap at $size with large text',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.8)),
              child: child!),
          home: ExpenseClaimDetailScreen(claim: {
            'id': 4,
            'staff_name': 'Staff member with a long name',
            'date': '2026-12-01',
            'status': 'pending',
            'total_amount': '123456.78',
            'remarks': 'Travel to several clinics with supporting details.',
            'items': [
              {
                'category_name': 'Travel and accommodation',
                'description':
                    'A long description of the journey and overnight accommodation.',
                'quantity': 4,
                'calculated_amount': '123456.78'
              }
            ],
          })));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
