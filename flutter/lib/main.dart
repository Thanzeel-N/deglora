import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/theme/app_theme.dart';
import 'core/network/api_client.dart';
import 'navigation/app_router.dart';
import 'utils/notification_service.dart';
import 'services/background_tracking.dart';
import 'providers/punch_provider.dart';

import 'package:flutter_web_plugins/url_strategy.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy();
  ApiClient.init().catchError((_) {});
  NotificationService.initialize();
  // Initialize background service so it's ready when staff punch in
  await BackgroundTrackingService.initialize();
  runApp(const ProviderScope(child: FieldworkApp()));
}

class FieldworkApp extends ConsumerWidget {
  const FieldworkApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    ref.watch(punchProvider);

    return MaterialApp.router(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      theme: AppTheme.light,
    );
  }
}
