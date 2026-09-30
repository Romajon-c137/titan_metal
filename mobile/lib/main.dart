import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app/app.dart';
import 'app/env.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  runApp(
    ProviderScope(
      overrides: [
        envProvider.overrideWithValue(const AppEnv.dev()),
      ],
      child: const CustomMessengerApp(),
    ),
  );
}
