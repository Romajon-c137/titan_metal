import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class PortSip {
  static const channel = MethodChannel('crm/portsip');
  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  static Future<bool> isInstalled() async {
    if (!isSupported) return false;
    return await channel.invokeMethod<bool>('isInstalled') ?? false;
  }

  static Future<void> dial(String phone) async {
    if (!isSupported) {
      throw PlatformException(
          code: 'unsupported_platform',
          message: 'Звонки через PortSIP доступны только на Android');
    }
    if (!RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(phone)) {
      throw PlatformException(
          code: 'invalid_number', message: 'Некорректный номер клиента');
    }
    await channel.invokeMethod<void>('dial', {'phone': phone});
  }
}
