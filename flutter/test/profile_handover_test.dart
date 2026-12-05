import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/core/network/api_client.dart';
import 'package:fieldwork_app/core/theme/app_theme.dart';
import 'package:fieldwork_app/models/user_model.dart';
import 'package:fieldwork_app/providers/auth_provider.dart';
import 'package:fieldwork_app/screens/profile/staff_profile_screen.dart';
import 'package:fieldwork_app/widgets/staff_handover_editor.dart';

class _Owner extends AuthNotifier {
  @override
  AuthState build() => const AuthState(
      isLoading: false,
      isAuthenticated: true,
      user: UserModel(id: 1, username: 'owner', role: 'owner'));
}

void main() {
  late List<RequestOptions> requests;
  late Map<String, dynamic> profile;
  setUp(() {
    requests = [];
    profile = {
      'id': 2,
      'username': 'staff',
      'first_name': 'Staff',
      'role': 'staff',
      'is_active': true,
      'salary_cycle_start_day': 1,
      'base_salary': '20000.00'
    };
    ApiClient.instance.interceptors.clear();
    ApiClient.instance.interceptors.add(InterceptorsWrapper(onRequest: (o, h) {
      requests.add(o);
      dynamic data = <dynamic>[];
      if (o.path == '/staff/2/' || o.path == '/staff/2/update/') {
        if (o.method == 'PATCH')
          profile.addAll(Map<String, dynamic>.from(o.data));
        data = profile;
      } else if (o.path.endsWith('/staff_options/')) {
        data = [
          {'id': 3, 'name': 'Previous staff', 'is_active': false}
        ];
      } else if (o.path == '/staff-handovers/') {
        data = {'results': [], 'next': null, 'count': 0};
      }
      h.resolve(Response(requestOptions: o, data: data));
    }));
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [authProvider.overrideWith(_Owner.new)],
        child: MaterialApp(theme: AppTheme.light, home: const StaffProfileScreen(staffId: 2))));
    await tester.pumpAndSettle();
    final editor = find.byType(StaffHandoverEditor);
    final section = find.ancestor(
        of: editor,
        matching: find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_SectionCard'));
    expect(section, findsOneWidget);
    expect(
        find.descendant(of: section, matching: find.text('WORK INFORMATION')),
        findsOneWidget);
    expect(find.text('Save handover'), findsNothing);
    await tester.ensureVisible(find.text('Edit Profile'));
    await tester.tap(find.text('Edit Profile'));
    await tester.pumpAndSettle();
    final toggle = find.descendant(of: editor, matching: find.byType(Switch));
    await tester.ensureVisible(toggle);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    final selector = find.descendant(
        of: editor, matching: find.byType(DropdownButtonFormField<int>));
    await tester.ensureVisible(selector);
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Previous staff (inactive)').last);
    await tester.pumpAndSettle();
  }

  testWidgets('Work Information handover uses the profile Save Changes button',
      (tester) async {
    await open(tester);
    await tester.ensureVisible(find.text('Save Changes'));
    await tester.tap(find.text('Save Changes'));
    await tester.pumpAndSettle();
    final patch = requests.singleWhere((r) => r.method == 'PATCH');
    expect(patch.path, '/staff/2/update/');
    expect(patch.data['handover_sources'], [3]);
    expect(requests.where((r) => r.path.endsWith('/configure/')), isEmpty);
  });

  testWidgets('Cancel discards unsaved handover changes', (tester) async {
    await open(tester);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final state = tester
        .state<StaffHandoverEditorState>(find.byType(StaffHandoverEditor));
    expect(state.sources, isNull);
    expect(find.byType(DropdownButtonFormField<int>), findsNothing);
    expect(requests.where((r) => r.method == 'PATCH' || r.method == 'POST'),
        isEmpty);
  });
}
