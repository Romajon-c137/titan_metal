import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

/// Хранилище access/refresh токенов и device_id. По умолчанию — flutter_secure_storage.
class TokenStorage {
  TokenStorage(this._storage);

  static const _accessKey = 'auth.access';
  static const _refreshKey = 'auth.refresh';
  static const _deviceKey = 'auth.device_id';
  static const _realtimeSeqPrefix = 'realtime.last_seq';

  final FlutterSecureStorage _storage;
  int _generation = 0;
  int get generation => _generation;

  Future<void> save({required String access, required String refresh}) async {
    await _storage.write(key: _accessKey, value: access);
    await _storage.write(key: _refreshKey, value: refresh);
  }

  Future<String?> readAccess() => _storage.read(key: _accessKey);
  Future<String?> readRefresh() => _storage.read(key: _refreshKey);

  Future<int?> readRealtimeSeq(String scope) async {
    final value = await _storage.read(key: '$_realtimeSeqPrefix.$scope');
    return value == null ? null : int.tryParse(value);
  }

  Future<void> saveRealtimeSeq(String scope, int seq) =>
      _storage.write(key: '$_realtimeSeqPrefix.$scope', value: '$seq');

  Future<void> clear() async {
    _generation++;
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }

  Future<String> ensureDeviceId() async {
    final existing = await _storage.read(key: _deviceKey);
    if (existing != null) return existing;
    final id = const Uuid().v4();
    await _storage.write(key: _deviceKey, value: id);
    return id;
  }
}

final tokenStorageProvider = Provider<TokenStorage>(
  (ref) => TokenStorage(const FlutterSecureStorage()),
);
