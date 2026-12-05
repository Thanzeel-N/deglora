import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/widgets/doctor_status_dialog.dart';

void main() {
  testWidgets('requires selection, supports multiple staff and cancellation',
      (tester) async {
    DoctorStatusSelection? result;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      return Scaffold(
          body: TextButton(
              onPressed: () async {
                result = await selectDoctorStatus(context,
                    doctorName: 'Doctor',
                    activate: false,
                    options: [
                      {
                        'id': 1,
                        'name': 'Original',
                        'is_original': true,
                        'is_active': true
                      },
                      {
                        'id': 2,
                        'name': 'Recipient',
                        'is_original': false,
                        'is_active': true
                      },
                    ]);
              },
              child: const Text('Open')));
    })));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull);
    await tester.tap(find.text('Original'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deactivate selected (1)'));
    await tester.pumpAndSettle();
    expect(result!.staffIds, [1]);
    expect(result!.isActive, isFalse);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<bool>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reactivate').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reactivate selected (2)'));
    await tester.pumpAndSettle();
    expect(result!.staffIds, [1, 2]);
    expect(result!.isActive, isTrue);
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
