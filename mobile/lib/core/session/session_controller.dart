import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backend_provider.dart';
import '../data/http_backend.dart';
import '../models/models.dart';

/// Состояние сессии в памяти приложения.
class SessionState {
  const SessionState({this.me, this.isRestoring = false, this.restoreError});
  final bool isRestoring;
  final Object? restoreError;
  final Me? me;
  bool get isAuthenticated => me != null;
  bool get isAdmin => me?.role == Role.admin;
  SessionState copyWith({Me? me}) => SessionState(me: me ?? this.me);
}

class SessionController extends Notifier<SessionState> {
  @override
  SessionState build() {
    final backend = ref.watch(backendProvider);
    bool disposed = false;
    ref.onDispose(() => disposed = true);
    final restoring = backend is HttpBackend && backend.currentMe == null;
    if (restoring) {
      Future.microtask(() => _restore(backend, () => disposed));
    }
    ref.listen(backendChangesProvider, (_, __) {
      if (!state.isRestoring && state.restoreError == null) {
        state = SessionState(me: backend.currentMe);
      }
    });
    return SessionState(me: backend.currentMe, isRestoring: restoring);
  }

  Future<void> _restore(HttpBackend backend, bool Function() disposed) async {
    try {
      await backend.restoreSession();
      if (!disposed()) state = SessionState(me: backend.currentMe);
    } catch (error) {
      if (!disposed()) {
        state = SessionState(restoreError: error);
      }
    }
  }

  void retryRestore() {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend || state.isRestoring) return;
    state = const SessionState(isRestoring: true);
    bool disposed = false;
    ref.onDispose(() => disposed = true);
    _restore(backend, () => disposed);
  }

  void setMe(Me me) => state = SessionState(me: me);

  void signOut() {
    ref.read(backendProvider).logout();
    state = const SessionState();
  }
}

final sessionControllerProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);
