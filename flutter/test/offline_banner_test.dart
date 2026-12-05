import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/providers/connectivity_provider.dart';
import 'package:fieldwork_app/providers/punch_provider.dart';
import 'package:fieldwork_app/widgets/offline_banner.dart';

class _Punch extends PunchNotifier {
  @override
  PunchState build() =>
      const PunchState(syncMessage: 'Punch status check failed');
}

void main() {
  testWidgets('punch error banner stays below the phone status bar',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        punchProvider.overrideWith(_Punch.new),
        isOnlineProvider.overrideWithValue(true),
      ],
      child: const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(padding: EdgeInsets.only(top: 32)),
          child: Scaffold(
            body: OfflineBanner(child: SizedBox.expand()),
          ),
        ),
      ),
    ));
    expect(tester.getTopLeft(find.text('Punch status check failed')).dy,
        greaterThanOrEqualTo(32));
    expect(tester.takeException(), isNull);
  });
}
