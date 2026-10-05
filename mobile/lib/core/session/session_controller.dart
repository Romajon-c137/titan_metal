import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/backend_provider.dart';
import '../data/http_backend.dart';
import '../models/models.dart';

/// Состояние сессии в памяти приложения.
class SessionState {
  const SessionState({this.me});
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
    if (backend is HttpBackend && backend.currentMe == null) {
      Future.microtask(() async {
        try {
          await backend.restoreSession();
          if (!disposed && state.me == null && backend.currentMe != null) {
            state = SessionState(me: backend.currentMe);
          }
        } catch (_) {/* Login stays available when restoration fails. */}
      });
    }
    ref.listen(backendChangesProvider, (_, __) {
      final me = backend.currentMe;
      if (state.me != null) state = SessionState(me: me);
    });
    return SessionState(me: backend.currentMe);
  }

  void setMe(Me me) => state = SessionState(me: me);

  void signOut() {
    ref.read(backendProvider).logout();
    state = const SessionState();
  }
}

final sessionControllerProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);
