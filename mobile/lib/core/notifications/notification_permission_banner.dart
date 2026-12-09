import 'dart:async';

import 'package:flutter/material.dart';

import '../data/http_backend.dart';
import 'android_notifications.dart';

class NotificationPermissionBanner extends StatefulWidget {
  const NotificationPermissionBanner({
    super.key,
    required this.backend,
    required this.child,
    required this.openRoute,
  });

  final HttpBackend backend;
  final Widget child;
  final ValueChanged<String> openRoute;

  @override
  State<NotificationPermissionBanner> createState() =>
      _NotificationPermissionBannerState();
}

class _NotificationPermissionBannerState
    extends State<NotificationPermissionBanner>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );
  StreamSubscription<void>? _routeListener;
  bool? _allowed;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _routeListener = AndroidNotifications.routeAvailable.listen((_) => _open());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_refresh());
      unawaited(_open());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateAnimation();
  }

  void _updateAnimation() {
    final animate =
        _allowed == false && !MediaQuery.disableAnimationsOf(context);
    if (animate && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!animate) {
      _pulse.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _open() async {
    final route = await AndroidNotifications.takeRoute();
    if (!mounted || route == null) return;
    if (RegExp(r'^/(orders|chats|requests)/[1-9][0-9]*$').hasMatch(route)) {
      widget.openRoute(route);
    }
  }

  Future<void> _refresh() async {
    final allowed = await AndroidNotifications.allowed();
    if (!mounted) return;
    setState(() => _allowed = allowed);
    _updateAnimation();
    if (allowed == true) {
      await widget.backend.enableAndroidNotifications();
    }
  }

  Future<void> _request() async {
    setState(() => _requesting = true);
    try {
      await AndroidNotifications.request();
      await _refresh();
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _routeListener?.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final visible = _allowed == false;
    const color = Color(0xffa35200);
    return Column(
      children: [
        if (visible)
          Material(
            color: const Color(0xfffff4df),
            child: SafeArea(
              bottom: false,
              child: AnimatedBuilder(
                animation: _pulse,
                builder: (context, child) => Container(
                  padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
                  decoration: BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                          color: color.withOpacity(.4 + _pulse.value * .5),
                          width: 2),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xffffac18)
                            .withOpacity(.13 + _pulse.value * .25),
                        blurRadius: 12,
                      ),
                    ],
                  ),
                  child: child,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.notifications_active_outlined,
                        color: color, size: 20),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Уведомления выключены',
                          style: TextStyle(
                              color: color, fontWeight: FontWeight.w600)),
                    ),
                    TextButton(
                      onPressed: _requesting ? null : _request,
                      child: const Text('Разрешить'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: visible,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}
