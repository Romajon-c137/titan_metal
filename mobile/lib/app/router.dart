import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/session/session_controller.dart';
import '../design_system/widgets/navigation_pill_item.dart';
import '../core/data/backend_provider.dart';
import '../features/auth/login_screen.dart';
import '../features/administration/administration_screen.dart';
import '../features/auth/otp_screen.dart';
import '../features/auth/set_password_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/calls/calls_screen.dart';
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
  static const orders = '/orders';
  static const requests = '/requests';
  static const more = '/more';

  static const administration = '/administration';
  static const contacts = '/contacts';
  static String contactEdit(int id) => '/contacts/$id/edit';

  static String orderDetails(int id) => '/orders/$id';
  static const createOrder = '/orders/new';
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
      if (loggedIn && !session.isAdmin && state.uri.path == AppRoutes.calls) {
        return AppRoutes.chats;
      }
      // Создание заказов и изменение контактов доступны администратору.
      if (loggedIn &&
          !session.isAdmin &&
          (state.uri.path == AppRoutes.createOrder ||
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
      ShellRoute(
        pageBuilder: (context, state, child) => NoTransitionPage(
          key: state.pageKey,
          child: Consumer(
            builder: (context, ref, _) => _MainShell(
              child: child,
              location: state.uri.path,
              session: ref.watch(sessionControllerProvider),
            ),
          ),
        ),
        routes: [
          GoRoute(path: '/', redirect: (_, __) => AppRoutes.orders),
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
            path: AppRoutes.calls,
            pageBuilder: (_, s) =>
                NoTransitionPage(key: s.pageKey, child: const CallsScreen()),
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
  const _MainShell(
      {required this.child, required this.location, required this.session});
  final Widget child;
  final String location;
  final SessionState session;

  @override
  ConsumerState<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<_MainShell>
    with WidgetsBindingObserver {
  Timer? _refresh;
  SessionState get session => widget.session;
  String get location => widget.location;
  Widget get child => widget.child;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        ref.invalidate(pendingNotificationsProvider);
      }
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed)
      ref.invalidate(pendingNotificationsProvider);
  }

  static const _all = <_NavItem>[
    _NavItem(
        branch: 1,
        icon: Icons.chat_bubble_outline,
        selectedIcon: Icons.chat_bubble,
        label: 'Чаты'),
    _NavItem(
        branch: 2,
        icon: Icons.format_list_bulleted_rounded,
        selectedIcon: Icons.format_list_bulleted_rounded,
        label: 'Заказы'),
    _NavItem(
        branch: 3,
        icon: Icons.mark_email_unread_outlined,
        selectedIcon: Icons.mark_email_unread,
        label: 'Запросы'),
    _NavItem(
        branch: 4,
        icon: Icons.grid_view_outlined,
        selectedIcon: Icons.grid_view,
        label: 'Ещё'),
  ];

  @override
  Widget build(BuildContext context) {
    final pendingCount =
        ref.watch(pendingNotificationsProvider).valueOrNull ?? 0;
    final visible = _all.where((n) => !n.adminOnly || session.isAdmin).toList();
    final currentIndex = location.startsWith(AppRoutes.chats)
        ? 1
        : location.startsWith(AppRoutes.calls)
            ? 1
            : location.startsWith(AppRoutes.orders)
                ? 2
                : location.startsWith(AppRoutes.requests)
                    ? 3
                    : location.startsWith(AppRoutes.more)
                        ? 4
                        : 0;
    final visualIndex = visible.indexWhere((n) => n.branch == currentIndex);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    const barHeight = 64.0;
    const outerRadius = 28.0;
    const innerRadius = 20.0;
    final selectedIndex = visualIndex < 0 ? 0 : visualIndex;

    return Scaffold(
      body: child,
      bottomNavigationBar: (location.startsWith(AppRoutes.chats) &&
                  MediaQuery.sizeOf(context).width >= 850) ||
              location.startsWith('${AppRoutes.chats}/') ||
              location == AppRoutes.createOrder
          ? null
          : SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: Container(
                height: barHeight,
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(outerRadius),
                  border: Border.all(
                      color: isDark
                          ? const Color(0xFF2F3644)
                          : const Color(0xFFE3E9F1)),
                  boxShadow: [
                    BoxShadow(
                      color: (isDark ? Colors.black : const Color(0xFF0F172A))
                          .withOpacity(isDark ? 0.55 : 0.10),
                      blurRadius: 28,
                      spreadRadius: -2,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                padding: const EdgeInsets.all(6),
                child: Row(
                  children: [
                    for (var i = 0; i < visible.length; i++)
                      Expanded(
                        child: NavigationPillItem(
                          icon: visible[i].icon,
                          selectedIcon: visible[i].selectedIcon,
                          label: visible[i].label,
                          selected: i == selectedIndex,
                          count: visible[i].branch == 3 ? pendingCount : 0,
                          radius: innerRadius,
                          onTap: () {
                            final branch = visible[i].branch;
                            context.go(const [
                              AppRoutes.home,
                              AppRoutes.chats,
                              AppRoutes.orders,
                              AppRoutes.requests,
                              AppRoutes.more
                            ][branch]);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

class _NavItem {
  const _NavItem({
    required this.branch,
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.adminOnly = false,
  });
  final int branch;
  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final bool adminOnly;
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
