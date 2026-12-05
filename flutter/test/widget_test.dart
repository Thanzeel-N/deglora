import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fieldwork_app/main.dart';

void main() {
  testWidgets('App starts without crashing', (WidgetTester tester) async {
    await tester.pumpWidget(const ProviderScope(child: FieldworkApp()));
    // Allow async initialization to settle past storage timeouts
    await tester.pump(const Duration(seconds: 7));
    // The app should render something without throwing
    expect(find.byType(FieldworkApp), findsOneWidget);
  });
}

