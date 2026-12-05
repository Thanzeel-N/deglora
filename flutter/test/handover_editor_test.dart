import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/widgets/staff_handover_editor.dart';

void main() {
  late List<Map<String, dynamic>> grants;
  late List<RequestOptions> requests;
  late bool failSave;
  setUp(() {
    grants = []; requests = []; failSave = false;
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      requests.add(o);
      dynamic data;
      if (o.path.endsWith('/staff_options/')) {
        data = [{'id': 2, 'name': 'Recipient', 'is_active': true},
          {'id': 3, 'name': 'Former staff', 'is_active': false}];
      } else if (o.method == 'POST') {
        if (failSave) {
          h.reject(DioException(requestOptions: o, type: DioExceptionType.connectionError));
          return;
        }
        grants = []; data = {'detail': 'Saved'};
      } else { data = {'results': grants, 'next': null, 'count': grants.length}; }
      h.resolve(Response(requestOptions: o, data: data));
    }));
  });

  testWidgets('toggle reveals staff selector and requires a choice', (tester) async {
    final key = GlobalKey<StaffHandoverEditorState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StaffHandoverEditor(key: key))));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<int>), findsNothing);
    expect(key.currentState!.sources, isNull);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(key.currentState!.validate(), isFalse);
    await tester.pump();
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Former staff (inactive)').last);
    await tester.pumpAndSettle();
    expect(key.currentState!.validate(), isTrue);
    expect(key.currentState!.sources, [3]);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<int>), findsNothing);
    expect(key.currentState!.sources, isEmpty);
  });

  testWidgets('existing access loads and off saves revocation, retry keeps selection', (tester) async {
    grants = [{'source': 3, 'revoked_at': null}];
    final key = GlobalKey<StaffHandoverEditorState>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body:
      StaffHandoverEditor(key: key, recipientId: 2, saveSeparately: true))));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    expect(find.widgetWithText(InputChip, 'Former staff'), findsOneWidget);
    expect(key.currentState!.sources, isNull);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    failSave = true;
    await tester.tap(find.text('Save handover'));
    await tester.pumpAndSettle();
    expect(key.currentState!.sources, isEmpty);
    expect(find.textContaining('Could not connect'), findsOneWidget);
    failSave = false;
    await tester.tap(find.text('Save handover'));
    await tester.pumpAndSettle();
    expect(requests.lastWhere((r) => r.method == 'POST').data, {'recipient': 2, 'sources': []});
    expect(key.currentState!.sources, isNull);
  });
}
