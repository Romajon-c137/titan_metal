import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models/models.dart';
import '../core/session/session_controller.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/otp_screen.dart';
import '../features/auth/set_password_screen.dart';
import '../features/chats/chat_screen.dart';
import '../features/chats/chats_screen.dart';
import '../features/contacts/contacts_screen.dart';
import '../features/home/home_screen.dart';
import '../features/more/more_screen.dart';
import '../features/order_requests/create_request_sheet.dart' show CreateRequestArgs;
import '../features/order_requests/request_detail_screen.dart';
import '../features/order_requests/requests_screen.dart';
import '../features/orders/create_order_screen.dart';
import '../features/orders/order_details_screen.dart';
import '../features/orders/orders_screen.dart';

class AppRoutes {
  static const login = '/login';
  static const otp = '/otp';
  static const setPassword = '/set-password';

  static const home = '/';
  static const chats = '/chats';
  static const orders = '/orders';
  static const requests = '/requests';
  static const more = '/more';

  static const contacts = '/contacts';

  static String orderDetails(int id) => '/orders/$id';
  static const createOrder = '/orders/new';
  static String chat(int id) => '/chats/$id';
  static String requestDetails(int id) => '/requests/$id';
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final session = ref.watch(sessionControllerProvider);

  return GoRouter(
    initialLocation: AppRoutes.home,
    refreshListenable: _RouterListenable(ref),
    redirect: (context, state) {
      final loggedIn = session.isAuthenticated;
      final authRoutes = {AppRoutes.login, AppRoutes.otp, AppRoutes.setPassword};
      final onAuth = authRoutes.contains(state.matchedLocation);
      if (!loggedIn && !onAuth) return AppRoutes.login;
      if (loggedIn && onAuth) return AppRoutes.home;
      return null;
    },
    routes: [
      GoRoute(path: AppRoutes.login, builder: (_, __) => const LoginScreen()),
      GoRoute(
        path: AppRoutes.otp,
        builder: (_, s) => OtpScreen(args: s.extra! as OtpArgs),
      ),
      GoRoute(
        path: AppRoutes.setPassword,
        builder: (_, s) => SetPasswordScreen(token: (s.extra! as Map)['token'] as String, phone: (s.extra! as Map)['phone'] as String),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _MainShell(shell: shell, session: session),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(path: AppRoutes.home, builder: (_, __) => const HomeScreen()),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: AppRoutes.chats,
              builder: (_, __) => const ChatsScreen(),
              routes: [
                GoRoute(path: ':id', builder: (_, s) => ChatScreen(conversationId: int.parse(s.pathParameters['id']!))),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: AppRoutes.orders,
              builder: (_, __) => const OrdersScreen(),
              routes: [
                GoRoute(path: 'new', builder: (_, __) => const CreateOrderScreen()),
                GoRoute(
                  path: ':id',
                  builder: (_, s) => OrderDetailsScreen(orderId: int.parse(s.pathParameters['id']!)),
                ),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: AppRoutes.requests,
              builder: (_, __) => const RequestsScreen(),
              routes: [
                GoRoute(
                  path: 'new',
                  builder: (_, s) => RequestDetailScreen.creating(args: s.extra! as CreateRequestArgs),
                ),
                GoRoute(
                  path: ':id',
                  builder: (_, s) => RequestDetailScreen(requestId: int.parse(s.pathParameters['id']!)),
                ),
              ],
            ),
          ]),
          StatefulShellBranch(routes: [
            GoRoute(
              path: AppRoutes.more,
              builder: (_, __) => const MoreScreen(),
              routes: [
                GoRoute(path: 'contacts', builder: (_, __) => const ContactsScreen()),
              ],
            ),
          ]),
        ],
      ),
    ],
  );
});

class _MainShell extends StatelessWidget {
  const _MainShell({required this.shell, required this.session});
  final StatefulNavigationShell shell;
  final SessionState session;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (i) => shell.goBranch(i, initialLocation: i == shell.currentIndex),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Главная'),
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), selectedIcon: Icon(Icons.chat_bubble), label: 'Чаты'),
          NavigationDestination(icon: Icon(Icons.assignment_outlined), selectedIcon: Icon(Icons.assignment), label: 'Заказы'),
          NavigationDestination(icon: Icon(Icons.assignment_late_outlined), selectedIcon: Icon(Icons.assignment_late), label: 'Запросы'),
          NavigationDestination(icon: Icon(Icons.more_horiz), selectedIcon: Icon(Icons.more_horiz), label: 'Ещё'),
        ],
      ),
    );
  }
}

class _RouterListenable extends ChangeNotifier {
  _RouterListenable(this._ref) {
    _ref.listen<SessionState>(sessionControllerProvider, (_, __) => notifyListeners());
  }
  final Ref _ref;
}
