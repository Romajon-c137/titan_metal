import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/backend_provider.dart';
import '../../core/errors/problem.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import 'chat_section_switcher.dart';
import 'order_status_avatar.dart';

class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key});
  @override
  ConsumerState<ChatsScreen> createState() => _S();
}

class _S extends ConsumerState<ChatsScreen> with WidgetsBindingObserver {
  Timer? _refresh;
  bool _loading = false;
  bool _active = true;
  String _msg = 'Загрузка...';
  List<Conversation> _list = const [];
  String _query = '';
  bool _searchVisible = false;
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _refresh = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_active && ModalRoute.of(context)?.isCurrent != false) _load();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_active) _load();
  }

  @override
  void dispose() {
    _refresh?.cancel();
    _searchController.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      final r = await ref.read(backendProvider).conversations();
      if (!mounted) return;
      setState(() {
        _list = r;
        _msg = r.isEmpty ? 'Нет чатов' : '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _msg = e is Problem
          ? e.userMessage
          : 'Не удалось загрузить чаты. Повторите попытку.');
    } finally {
      _loading = false;
    }
  }

  String _hhmm(DateTime d) {
    final today = DateUtils.dateOnly(DateTime.now());
    final day = DateUtils.dateOnly(d);
    if (day == today.subtract(const Duration(days: 1))) return 'Вчера';
    if (day != today)
      return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';
    final h = d.hour.toString().padLeft(2, '0');
    final m = d.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(sessionControllerProvider).isAdmin;
    final filtered = _list
        .where((c) => '${c.title} ${c.phone} ${c.lastMessagePreview}'
            .toLowerCase()
            .contains(_query.toLowerCase()))
        .toList();
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
          toolbarHeight: 0,
          automaticallyImplyLeading: false,
          bottom: PreferredSize(
              preferredSize: Size.fromHeight(
                  (isAdmin ? 76 : 60) + (_searchVisible ? 64 : 0)),
              child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Column(children: [
                    Row(children: [
                      if (isAdmin)
                        const Expanded(
                            child: ChatSectionSwitcher(
                                callsSelected: false, padding: EdgeInsets.zero))
                      else
                        const Spacer(),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: _searchVisible ? 'Закрыть поиск' : 'Поиск',
                        onPressed: () {
                          setState(() {
                            _searchVisible = !_searchVisible;
                            if (!_searchVisible) {
                              _searchController.clear();
                              _query = '';
                              FocusScope.of(context).unfocus();
                            }
                          });
                        },
                        icon: Icon(_searchVisible ? Icons.close : Icons.search),
                        style: IconButton.styleFrom(
                          foregroundColor:
                              Theme.of(context).colorScheme.primary,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withOpacity(0.10),
                          minimumSize: const Size(44, 44),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ]),
                    if (_searchVisible) ...[
                      const SizedBox(height: 8),
                      TextField(
                          controller: _searchController,
                          autofocus: true,
                          decoration: const InputDecoration(
                              hintText: 'Имя, телефон или сообщение',
                              prefixIcon: Icon(Icons.search)),
                          onChanged: (v) => setState(() => _query = v)),
                    ],
                  ])))),
      body: Column(children: [
        Expanded(
            child: RefreshIndicator(
          onRefresh: _load,
          child: filtered.isEmpty
              ? ListView(children: [
                  Padding(
                      padding: const EdgeInsets.all(32),
                      child: Center(
                          child:
                              Text(_list.isEmpty ? _msg : 'Ничего не найдено')))
                ])
              : ListView.separated(
                  itemCount: filtered.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, indent: 86, endIndent: 16),
                  itemBuilder: (_, i) {
                    final c = filtered[i];
                    final initial = c.title.isNotEmpty
                        ? c.title.characters.first.toUpperCase()
                        : '?';
                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      horizontalTitleGap: 14,
                      leading: OrderStatusAvatar(
                        status: c.latestOrderStatus,
                        radius: 27,
                        backgroundColor: const Color(0xFFE0EFFE),
                        child: c.isGroup
                            ? const Icon(Icons.group_rounded)
                            : Text(initial,
                                style: const TextStyle(
                                    color: Color(0xFF1D75DD),
                                    fontWeight: FontWeight.w800)),
                      ),
                      title: Text(c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontWeight: c.unreadCount > 0
                                  ? FontWeight.w800
                                  : FontWeight.w700,
                              fontSize: 16)),
                      subtitle: Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (c.phone.isNotEmpty && c.title != c.phone)
                                  Text(c.phone,
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: Color(0xff718096))),
                                Text(_preview(c.lastMessagePreview),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 13,
                                        color: c.unreadCount > 0
                                            ? Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                            : const Color(0xff718096))),
                              ])),
                      trailing: SizedBox(
                        width: 56,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (c.lastMessageAt != null)
                              Text(_hhmm(c.lastMessageAt!.toLocal()),
                                  style: const TextStyle(
                                      color: Color(0xFF6F7A94),
                                      fontSize: 11,
                                      height: 1)),
                            if (c.unreadCount > 0) ...[
                              const SizedBox(height: 2),
                              Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 2),
                                decoration: const BoxDecoration(
                                    color: Color(0xFF1D75DD),
                                    shape: BoxShape.circle),
                                constraints: const BoxConstraints.tightFor(
                                    width: 20, height: 20),
                                alignment: Alignment.center,
                                child: Text(
                                    c.unreadCount > 99
                                        ? '99+'
                                        : '${c.unreadCount}',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800)),
                              ),
                            ],
                          ],
                        ),
                      ),
                      onTap: () async {
                        await context.push('/chats/${c.id}');
                        if (mounted) _load();
                      },
                    );
                  },
                ),
        )),
      ]),
    );
  }

  String _preview(String value) {
    const labels = {
      '[image]': 'Фото',
      '[video]': 'Видео',
      '[voice]': 'Голосовое сообщение',
      '[audio]': 'Аудио',
      '[document]': 'Документ',
      '[location]': 'Геопозиция',
      '[contact]': 'Контакт',
      '[poll]': 'Опрос'
    };
    return labels[value] ?? (value.isEmpty ? 'Начать переписку' : value);
  }
}
