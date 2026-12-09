import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/session/session_controller.dart';
import '../design_system/widgets/bottom_navigation.dart';
import '../core/data/backend_provider.dart';
import '../features/auth/login_screen.dart';
import '../features/assistant/assistant_screen.dart';
import '../features/assistant/assistant_chat_screen.dart';
import '../features/administration/administration_screen.dart';
import '../features/auth/otp_screen.dart';
import '../features/auth/set_password_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/calls/staff_calls_screen.dart';
import '../features/contacts/contacts_screen.dart';
import '../features/contacts/contact_edit_screen.dart';
import '../features/more/more_screen.dart';
import '../features/order_requests/create_request_sheet.dart'
    show CreateRequestArgs;
import '../features/order_requests/request_detail_screen.dart';
import '../features/order_requests/requests_screen.dart';
import '../features/orders/create_order_screen.dart';
import '../features/orders/order_details_screen.dart';
import '../features/orders/orders_screen.dart';

class AppRoutes {
  static const startup = '/startup';
  static const login = '/login';
  static const otp = '/otp';
  static const setPassword = '/set-password';

  static const home = '/orders';
  static const chats = '/chats';
  static const calls = '/calls';
  static String callHistory(String phone) =>
      '$calls/history/${Uri.encodeComponent(phone)}';
  static const orders = '/orders';
  static const requests = '/requests';
  static const more = '/more';
  static const assistant = '/more/assistant';
  static const assistantReports = '/more/assistant/reports';

  static const administration = '/administration';
  static const contacts = '/contacts';
  static String contactEdit(int id) => '/contacts/$id/edit';

  static String orderDetails(int id) => '/orders/$id';
  static const createOrder = '/orders/new';
  static const createOrderFromCall = '/calls/new-order';
  static String chat(int id) => '/chats/$id';
  static String requestDetails(int id) => '/requests/$id';
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final listenable = _RouterListenable(ref);
  final router = GoRouter(
    initialLocation: AppRoutes.home,
    refreshListenable: listenable,
    redirect: (context, state) {
      final session = ref.read(sessionControllerProvider);
      if (session.isRestoring || session.restoreError != null) {
        return state.matchedLocation == AppRoutes.startup
            ? null
            : AppRoutes.startup;
      }
      final loggedIn = session.isAuthenticated;
      if (state.matchedLocation == AppRoutes.startup) {
        return loggedIn ? AppRoutes.home : AppRoutes.login;
      }
      final authRoutes = {
        AppRoutes.login,
        AppRoutes.otp,
        AppRoutes.setPassword
      };
      final onAuth = authRoutes.contains(state.matchedLocation);
      final id = state.pathParameters['id'];
      if (id != null && (int.tryParse(id) == null || int.parse(id) <= 0)) {
        return loggedIn ? AppRoutes.home : AppRoutes.login;
      }
      if (state.matchedLocation == AppRoutes.otp && state.extra is! OtpArgs) {
        return AppRoutes.login;
      }
      if (state.matchedLocation == AppRoutes.setPassword) {
        final extra = state.extra;
        if (extra is! Map ||
            extra['token'] is! String ||
            extra['phone'] is! String) {
          return AppRoutes.login;
        }
      }
      if (state.uri.path == '/requests/new' &&
          state.extra is! CreateRequestArgs) {
        return loggedIn ? AppRoutes.requests : AppRoutes.login;
      }

      if (!loggedIn && !onAuth) return AppRoutes.login;
      if (loggedIn && onAuth) return AppRoutes.home;
      // Создание заказов и изменение контактов доступны администратору.
      if (loggedIn &&
          !session.isAdmin &&
          (state.uri.path == AppRoutes.createOrder ||
              state.uri.path == AppRoutes.createOrderFromCall ||
              state.uri.path == AppRoutes.assistant ||
              state.uri.path == AppRoutes.assistantReports ||
              state.uri.path.startsWith('/contacts/') ||
              state.uri.path == '/more/contacts' ||
              state.uri.path.startsWith(AppRoutes.administration))) {
        return AppRoutes.home;
      }
      return null;
    },
    routes: [
      GoRoute(
        path: AppRoutes.startup,
        builder: (_, __) => const _StartupScreen(),
      ),
      GoRoute(
          path: AppRoutes.administration,
          pageBuilder: (_, s) => NoTransitionPage(
              key: s.pageKey, child: const AdministrationScreen())),
      GoRoute(
          path: '/contacts/:id/edit',
          pageBuilder: (_, s) => NoTransitionPage(
              key: s.pageKey,
              child: ContactEditScreen(
                  contactId: int.parse(s.pathParameters['id']!)))),
      GoRoute(
          path: AppRoutes.login,
          pageBuilder: (_, s) =>
              NoTransitionPage(key: s.pageKey, child: const LoginScreen())),
      GoRoute(
        path: AppRoutes.otp,
        pageBuilder: (_, s) => NoTransitionPage(
            key: s.pageKey, child: OtpScreen(args: s.extra! as OtpArgs)),
      ),
      GoRoute(
        path: AppRoutes.setPassword,
        pageBuilder: (_, s) => NoTransitionPage(
            key: s.pageKey,
            child: SetPasswordScreen(
                token: (s.extra! as Map)['token'] as String,
                phone: (s.extra! as Map)['phone'] as String)),
      ),
      GoRoute(
        path: '${AppRoutes.calls}/history/:phone',
        pageBuilder: (_, state) => NoTransitionPage(
          key: state.pageKey,
          child:
              StaffCallsScreen(historyNumber: state.pathParameters['phone']!),
        ),
      ),
      GoRoute(
        path: AppRoutes.createOrderFromCall,
        pageBuilder: (_, state) => NoTransitionPage(
          key: state.pageKey,
          child: CreateOrderScreen(args: state.extra as CreateOrderArgs?),
        ),
      ),
      ShellRoute(
        pageBuilder: (context, state, child) => NoTransitionPage(
          key: state.pageKey,
          child: _MainShell(child: child, location: state.uri.path),
        ),
        routes: [
          GoRoute(path: '/', redirect: (_, __) => AppRoutes.orders),
          GoRoute(
            path: AppRoutes.calls,
            pageBuilder: (_, s) => NoTransitionPage(
                key: s.pageKey, child: const StaffCallsScreen()),
          ),
          GoRoute(
            path: AppRoutes.chats,
            pageBuilder: (_, s) =>
                NoTransitionPage(key: s.pageKey, child: const ChatsScreen()),
            routes: [
              GoRoute(
                  path: ':id',
                  pageBuilder: (_, s) => NoTransitionPage(
                      key: s.pageKey,
                      child: ChatsScreen(
                          conversationId: int.parse(s.pathParameters['id']!)))),
            ],
          ),
          GoRoute(
            path: AppRoutes.orders,
            pageBuilder: (_, s) =>
                NoTransitionPage(key: s.pageKey, child: const OrdersScreen()),
            routes: [
              GoRoute(
                  path: 'new',
                  pageBuilder: (_, s) => NoTransitionPage(
                      key: s.pageKey,
                      child: CreateOrderScreen(
                          args: s.extra as CreateOrderArgs?))),
              GoRoute(
                path: ':id',
                pageBuilder: (_, s) => NoTransitionPage(
                    key: s.pageKey,
                    child: OrderDetailsScreen(
                        orderId: int.parse(s.pathParameters['id']!))),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.requests,
            pageBuilder: (_, s) =>
                NoTransitionPage(key: s.pageKey, child: const RequestsScreen()),
            routes: [
              GoRoute(
                path: 'new',
                pageBuilder: (_, s) => NoTransitionPage(
                    key: s.pageKey,
                    child: RequestDetailScreen.creating(
                        args: s.extra! as CreateRequestArgs)),
              ),
              GoRoute(
                path: ':id',
                pageBuilder: (_, s) => NoTransitionPage(
                    key: s.pageKey,
                    child: RequestDetailScreen(
                        requestId: int.parse(s.pathParameters['id']!))),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.more,
            pageBuilder: (_, s) =>
                NoTransitionPage(key: s.pageKey, child: const MoreScreen()),
            routes: [
              GoRoute(
                path: 'assistant',
                pageBuilder: (_, s) => NoTransitionPage(
                    key: s.pageKey, child: const AssistantChatScreen()),
                routes: [
                  GoRoute(
                    path: 'reports',
                    builder: (_, __) => const AssistantScreen(),
                  ),
                ],
              ),
              GoRoute(
                  path: 'contacts',
                  pageBuilder: (_, s) => NoTransitionPage(
                      key: s.pageKey, child: const ContactsScreen())),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(() {
    router.dispose();
    listenable.dispose();
  });
  return router;
});

class _MainShell extends ConsumerStatefulWidget {
  const _MainShell({required this.child, required this.location});
  final Widget child;
  final String location;

  @override
  ConsumerState<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<_MainShell>
    with WidgetsBindingObserver {
  String get location => widget.location;
  Widget get child => widget.child;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed)
      ref.invalidate(pendingNotificationsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final pendingCount =
        ref.watch(pendingNotificationsProvider).valueOrNull ?? 0;
    final selectedPath =
        location.startsWith(AppRoutes.requests) ? AppRoutes.more : location;
    final items = [
      const BottomNavItem(
          id: AppRoutes.orders, label: 'Заказы', icon: BottomNavIcon.orders),
      const BottomNavItem(
          id: AppRoutes.calls, label: 'Звонки', icon: BottomNavIcon.calls),
      const BottomNavItem(
          id: AppRoutes.chats, label: 'Чаты', icon: BottomNavIcon.chats),
      BottomNavItem(
          id: AppRoutes.more,
          label: 'Ещё',
          icon: BottomNavIcon.more,
          count: pendingCount),
    ];
    final selected = items
        .firstWhere((item) => selectedPath.startsWith(item.id),
            orElse: () => items.first)
        .id;

    return Scaffold(
      body: child,
      bottomNavigationBar: location.startsWith('${AppRoutes.chats}/') ||
              location == AppRoutes.createOrder
          ? null
          : BottomNavigation(
              items: items,
              selected: selected,
              onSelect: (path) => context.go(path),
            ),
    );
  }
}

class _RouterListenable extends ChangeNotifier {
  _RouterListenable(this._ref) {
    _ref.listen<SessionState>(
        sessionControllerProvider, (_, __) => notifyListeners());
  }
  final Ref _ref;
}

class _StartupScreen extends ConsumerWidget {
  const _StartupScreen();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: session.restoreError == null
              ? const CircularProgressIndicator()
              : Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                          'Не удалось восстановить сессию. Проверьте подключение.'),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: ref
                            .read(sessionControllerProvider.notifier)
                            .retryRestore,
                        child: const Text('Повторить'),
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
