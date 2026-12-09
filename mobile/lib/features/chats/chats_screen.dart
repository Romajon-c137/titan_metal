import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/errors/problem.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../core/time/bishkek_time.dart';
import 'chat_appearance.dart';
import 'chat_screen.dart';
import 'order_status_avatar.dart';

class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key, this.conversationId});
  final int? conversationId;
  @override
  ConsumerState<ChatsScreen> createState() => _ChatsState();
}

class _ChatsState extends ConsumerState<ChatsScreen>
    with WidgetsBindingObserver {
  List<Conversation> _chats = [];
  Timer? _timer;
  bool _loading = false, _active = true;
  bool _refreshQueued = false, _forceRefreshQueued = false;
  bool _searchVisible = false;
  String _query = '', _error = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_active) _load(force: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (_active) _load(force: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load({bool force = false}) async {
    if (_loading) {
      _refreshQueued = true;
      _forceRefreshQueued = _forceRefreshQueued || force;
      return;
    }
    _loading = true;
    try {
      final backend = ref.read(backendProvider);
      if (force && backend is HttpBackend) {
        backend.invalidateConversationsCache();
      }
      final chats = await backend.conversations();
      if (mounted)
        setState(() {
          _chats = chats;
          _error = '';
        });
    } catch (_) {
      if (mounted) setState(() => _error = 'Не удалось загрузить чаты');
    } finally {
      _loading = false;
      if (mounted && _refreshQueued) {
        final force = _forceRefreshQueued;
        _refreshQueued = false;
        _forceRefreshQueued = false;
        unawaited(_load(force: force));
      }
    }
  }

  String _preview(String value) {
    const types = {
      'image': 'Изображение',
      'voice': 'Голосовое сообщение',
      'audio': 'Голосовое сообщение',
      'document': 'Документ',
      'video': 'Видео',
      'call': 'Пропущенный звонок',
    };
    for (final entry in types.entries) {
      if (value.startsWith('[${entry.key}]')) return entry.value;
    }
    return value.isEmpty ? 'Начать переписку' : value;
  }

  String _time(DateTime? date) {
    if (date == null) return '';
    final d = bishkekTime(date);
    if (DateUtils.isSameDay(d, bishkekNow()))
      return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}';
  }

  Future<void> _archiveChat(Conversation chat) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить чат из списка?'),
        content: Text(
            '«${chat.title}» пропадёт из списка. Вся история сообщений сохранится.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Отмена')),
          FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Удалить из списка')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref.read(backendProvider).archiveConversation(chat.id);
      if (!mounted) return;
      setState(() => _chats.removeWhere((item) => item.id == chat.id));
      if (widget.conversationId == chat.id) context.go('/chats');
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Чат удалён из списка')));
    } on Problem catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.userMessage)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(backendChangesProvider, (_, next) {
      if (next.hasValue && _active) _load();
    });
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final isAdmin = ref.watch(sessionControllerProvider).isAdmin;
    final theme = ThemeData.light().copyWith(
      scaffoldBackgroundColor: Colors.white,
      colorScheme:
          ColorScheme.fromSeed(seedColor: chatAccent, surface: Colors.white),
      appBarTheme: const AppBarTheme(
          backgroundColor: Colors.white,
          foregroundColor: Color(0xff444444),
          elevation: 0,
          surfaceTintColor: Colors.transparent),
      dividerColor: const Color(0xffeeeeee),
    );
    final list = _chats
        .where((c) => '${c.title} ${c.phone} ${c.lastMessagePreview}'
            .toLowerCase()
            .contains(_query.toLowerCase()))
        .toList();
    final sidebar = Column(children: [
      Container(
          height: 60,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: const BoxDecoration(
              color: chatChrome,
              border: Border(bottom: BorderSide(color: chatLine))),
          child: Row(children: [
            const Expanded(
                child: Text('Переписки',
                    style: TextStyle(
                        fontSize: 20,
                        color: chatInk,
                        fontWeight: FontWeight.w700))),
            IconButton(
                tooltip: _searchVisible ? 'Закрыть поиск' : 'Поиск',
                onPressed: () {
                  setState(() {
                    _searchVisible = !_searchVisible;
                    if (!_searchVisible) _query = '';
                  });
                  if (!_searchVisible) FocusScope.of(context).unfocus();
                },
                icon: Icon(_searchVisible ? Icons.close : Icons.search,
                    color: chatAccent)),
            IconButton(
                tooltip: 'Контакты',
                onPressed: () => context.push('/more/contacts'),
                icon: const Icon(Icons.add, color: Colors.grey)),
            IconButton(
                tooltip: 'Звонки',
                onPressed: () => context.push('/calls'),
                icon:
                    const Icon(Icons.phone_outlined, color: Color(0xff1d75dd))),
          ])),
      if (_searchVisible)
        Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
            child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                    hintText: 'Поиск',
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    contentPadding: const EdgeInsets.all(12),
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(4),
                        borderSide:
                            const BorderSide(color: Color(0xffdddddd)))))),
      Expanded(
          child: RefreshIndicator(
              onRefresh: () => _load(force: true),
              child: list.isEmpty
                  ? ListView(children: [
                      Padding(
                          padding: const EdgeInsets.all(28),
                          child: Text(_error.isNotEmpty
                              ? _error
                              : _loading
                                  ? 'Загрузка…'
                                  : 'Нет чатов'))
                    ])
                  : ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, indent: 74),
                      itemBuilder: (_, i) {
                        final c = list[i];
                        return Material(
                            color: widget.conversationId == c.id
                                ? chatSelection
                                : Colors.white,
                            child: InkWell(
                              onTap: () => wide
                                  ? context.go('/chats/${c.id}')
                                  : context.push('/chats/${c.id}'),
                              onLongPress:
                                  isAdmin ? () => _archiveChat(c) : null,
                              child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 11),
                                  child: Row(children: [
                                    OrderStatusAvatar(
                                        radius: 22,
                                        status: c.latestOrderStatus,
                                        backgroundColor: chatMuted,
                                        backgroundImage: c.avatarUrl.isNotEmpty
                                            ? CachedNetworkImageProvider(
                                                c.avatarUrl)
                                            : null,
                                        child: Icon(
                                            c.isGroup
                                                ? Icons.group
                                                : Icons.person,
                                            color: Colors.white,
                                            size: 26)),
                                    const SizedBox(width: 12),
                                    Expanded(
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                          Text(c.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 15,
                                                  fontWeight: FontWeight.w600,
                                                  color: chatInk)),
                                          const SizedBox(height: 4),
                                          Text(_preview(c.lastMessagePreview),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 14,
                                                  color: chatMuted))
                                        ])),
                                    const SizedBox(width: 8),
                                    Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.end,
                                        children: [
                                          Text(_time(c.lastMessageAt),
                                              style: const TextStyle(
                                                  fontSize: 11,
                                                  color: Colors.grey)),
                                          const SizedBox(height: 8),
                                          if (c.unreadCount > 0)
                                            Container(
                                                padding:
                                                    const EdgeInsets.all(5),
                                                decoration: const BoxDecoration(
                                                    color: chatAccent,
                                                    shape: BoxShape.circle),
                                                child: Text('${c.unreadCount}',
                                                    style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 11)))
                                        ]),
                                  ])),
                            ));
                      },
                    ))),
    ]);
    return Theme(
        data: theme,
        child: Scaffold(
            body: SafeArea(
                child: wide
                    ? Row(children: [
                        SizedBox(
                            width: (MediaQuery.sizeOf(context).width * .24)
                                .clamp(300.0, 390.0),
                            child: sidebar),
                        const VerticalDivider(
                            width: 1, color: Color(0xffdddddd)),
                        Expanded(
                            child: widget.conversationId == null
                                ? const ChatWallpaper(
                                    child: Center(
                                      child: Text('Выберите чат',
                                          style: TextStyle(
                                              color: chatMuted, fontSize: 16)),
                                    ),
                                  )
                                : ChatScreen(
                                    key: ValueKey(widget.conversationId),
                                    conversationId: widget.conversationId!)),
                      ])
                    : widget.conversationId == null
                        ? sidebar
                        : ChatScreen(
                            key: ValueKey(widget.conversationId),
                            conversationId: widget.conversationId!))));
  }
}
