import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AndroidNotifications {
  static const _channel = MethodChannel('crm/android_notifications');
  static final StreamController<void> _routes = StreamController<void>.broadcast(
    onListen: () => _channel.setMethodCallHandler((call) async {
      if (call.method == 'routeAvailable') _routes.add(null);
    }),
  );

  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Stream<void> get routeAvailable => _routes.stream;

  static Future<bool?> allowed() async {
    try {
      return await _channel.invokeMethod<bool>('allowed');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<void> request() => _channel.invokeMethod<void>('request');

  static Future<String?> takeRoute() async {
    try {
      return await _channel.invokeMethod<String>('takeRoute');
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool> registered(String user, String endpoint) async =>
      await _channel.invokeMethod<bool>(
        'registered',
        {'user': user, 'endpoint': endpoint},
      ) ??
      false;

  static Future<void> configure({
    required String user,
    required String endpoint,
    required String token,
    required int cursor,
  }) =>
      _channel.invokeMethod<void>('configure', {
        'user': user,
        'endpoint': endpoint,
        'token': token,
        'cursor': cursor,
      });

  static Future<void> refresh() => _dispatch('refresh');

  static Future<void> clear() => _dispatch('clear');

  static Future<void> _dispatch(String action) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod<void>(action);
    } on PlatformException {
      // Notification delivery must not interrupt the CRM session.
    } on MissingPluginException {
      // The native channel is available in Android builds only.
    }
  }
}
