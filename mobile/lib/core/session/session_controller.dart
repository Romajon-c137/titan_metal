import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../fake/fake_backend.dart';
import '../models/models.dart';

/// Состояние сессии в памяти приложения. В fake-режиме работает поверх FakeBackend.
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
    final backend = ref.watch(fakeBackendProvider);
    ref.listen(fakeBackendChangesProvider, (_, __) {
      final me = backend.currentMe;
      if (me != null && state.me != null) state = SessionState(me: me);
    });
    return SessionState(me: backend.currentMe);
  }

  void setMe(Me me) => state = SessionState(me: me);

  void signOut() {
    ref.read(fakeBackendProvider).logout();
    state = const SessionState();
  }
}

final sessionControllerProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);

/// Прокси-стрим изменений backend для перерасчёта me.
final fakeBackendChangesProvider = StreamProvider<void>((ref) => ref.watch(fakeBackendProvider).changes);
