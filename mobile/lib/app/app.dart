import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/data/backend_provider.dart';
import '../core/data/http_backend.dart';
import '../core/notifications/android_notifications.dart';
import '../core/notifications/notification_permission_banner.dart';
import '../core/session/session_controller.dart';
import '../design_system/theme.dart';
import 'router.dart';

class CustomMessengerApp extends ConsumerWidget {
  const CustomMessengerApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'Titan Metal',
      debugShowCheckedModeBanner: false,
      routerConfig: router,
      builder: (context, child) {
        final content = child ?? const SizedBox.shrink();
        if (!AndroidNotifications.supported) return content;
        return Consumer(builder: (_, ref, __) {
          final session = ref.watch(sessionControllerProvider);
          final backend = ref.watch(backendProvider);
          if (session.me == null || backend is! HttpBackend) return content;
          return NotificationPermissionBanner(
            key: ValueKey(session.me!.id),
            backend: backend,
            openRoute: router.go,
            child: content,
          );
        });
      },
      theme: buildLightTheme(),
      darkTheme: buildDarkTheme(),
      themeMode: ThemeMode.light,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('ru'),
        Locale('en'),
      ],
      locale: const Locale('ru'),
    );
  }
}
