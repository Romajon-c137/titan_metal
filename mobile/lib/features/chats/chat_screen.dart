import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:record/record.dart';
import 'package:path_provider/path_provider.dart';
import 'package:geolocator/geolocator.dart';
import 'audio_message_player.dart';
import 'chat_appearance.dart';
import '../../design_system/widgets/photo_viewer.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import '../../app/router.dart';
import '../orders/create_order_screen.dart';

import '../../core/data/backend_provider.dart';
import '../../core/session/session_controller.dart';
import '../../core/data/http_backend.dart';
import '../../core/models/models.dart';
import '../../core/errors/problem.dart';
import '../../core/time/bishkek_time.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/phone_field.dart';
part 'chat_composer_actions.dart';

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.conversationId});
  final int conversationId;

  @override
  ConsumerState<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends ConsumerState<ChatScreen>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _scroll = ScrollController();
  Future<List<ChatMessage>>? _future;
  List<ChatMessage> _latestMessages = const [];
  List<ChatMessage> _olderMessages = const [];
  int? _nextBeforeId;
  bool _loadingOlder = false;
  bool _refreshQueued = false;
  bool _forceRefreshQueued = false;
  bool _sending = false;
  bool _loadingMessages = false;
  final _recorder = AudioRecorder();
  Timer? _poll, _clock, _sendStatusPoll;
  bool _recording = false;
  bool _stoppingVoice = false, _appActive = true;
  int _seconds = 0;
  String _title = 'Чат';
  String _phone = '';
  String _dialPhone = '';
  String _callMode = '';
  String _avatarUrl = '';
  String _connectionState = '';
  int? _lastMessageId;
  int _lastReadIncomingId = 0;
  int? _contactId;
  bool _showNewMessages = false;
  bool _contactBusy = false, _callBusy = false;
  bool _isGroup = false;
  ChatMessage? _reply;
  String? _voicePath;
  final Set<int> _handledRecipientErrors = {};
  bool _recipientErrorDialogOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _poll = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_appActive &&
          ModalRoute.of(context)?.isCurrent != false &&
          !_sending &&
          !_recording) {
        _load(force: true);
        _loadTitle(force: true);
      }
    });
    _loadTitle(force: true);
    _loadDialTarget();
  }

  Future<void> _loadDialTarget() async {
    try {
      final plan =
          await ref.read(backendProvider).chatCallTarget(widget.conversationId);
      if (mounted) {
        setState(() {
          _callMode = plan.mode;
          _dialPhone = plan.phone.replaceAll(RegExp(r'[^0-9+]'), '');
        });
      }
    } catch (_) {
      // Повторим по нажатию, если номер ещё не успел загрузиться.
    }
  }

  void _loadTitle({bool force = false}) {
    final backend = ref.read(backendProvider);
    if (force && backend is HttpBackend) {
      backend.invalidateConversationsCache();
    }
    backend.conversations().then((list) {
      for (final c in list) {
        if (c.id == widget.conversationId && mounted)
          setState(() {
            _title = c.title;
            _contactId = c.contactId;
            _isGroup = c.isGroup;
            _phone = c.phone;
            _connectionState = c.connectionState;
            _avatarUrl = c.avatarUrl;
          });
      }
    }).catchError((Object _) {});
  }

  Future<void> _callClient() async {
    if (_callBusy) return;
    if (_callMode.isEmpty) {
      _notice('Номер ещё загружается. Нажмите кнопку ещё раз.');
      _loadDialTarget();
      return;
    }
    setState(() => _callBusy = true);
    try {
      if (_callMode == 'pbx_callback') {
        await ref.read(backendProvider).startChatCall(widget.conversationId);
        if (mounted) {
          _notice(
              'Zoiper сейчас позвонит. Ответьте для соединения с клиентом.');
        }
        return;
      }
      if (_dialPhone.isEmpty) throw StateError('phone_not_available');
      final opened = await launchUrl(
        Uri(scheme: 'zoiper', path: _dialPhone),
        mode: kIsWeb
            ? LaunchMode.platformDefault
            : LaunchMode.externalApplication,
        webOnlyWindowName: kIsWeb ? '_top' : null,
      );
      if (!opened) throw StateError('zoiper_not_available');
    } catch (error) {
      if (!mounted) return;
      final message =
          error is Problem ? error.userMessage : 'Не удалось открыть Zoiper';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(message),
          action: error is Problem
              ? null
              : SnackBarAction(
                  label: 'Установить',
                  onPressed: () => launchUrl(
                      Uri.parse(
                          'https://www.zoiper.com/en/voip-softphone/download/current'),
                      mode: LaunchMode.externalApplication))));
    } finally {
      if (mounted) setState(() => _callBusy = false);
    }
  }

  Future<void> _openClient({bool createOrder = false}) async {
    if (_contactBusy || !ref.read(sessionControllerProvider).isAdmin) return;
    setState(() => _contactBusy = true);
    try {
      final contact = await ref
          .read(backendProvider)
          .contactFromChat(widget.conversationId);
      if (!mounted) return;
      if (createOrder) {
        await context.push(AppRoutes.createOrder,
            extra: CreateOrderArgs(
                contact: contact, conversationId: widget.conversationId));
      } else {
        await context.push(AppRoutes.contactEdit(contact.id));
      }
      if (mounted) _loadTitle();
    } catch (_) {
      _notice('Не удалось открыть клиента. Попробуйте ещё раз.');
    } finally {
      if (mounted) setState(() => _contactBusy = false);
    }
  }

  Future<void> _draftOrder() async {
    final backend = ref.read(backendProvider);
    if (_contactBusy || backend is! HttpBackend) return;
    setState(() => _contactBusy = true);
    try {
      final draft = await backend.assistantOrderDraft(widget.conversationId);
      if (!mounted) return;
      final contactId = (draft['contact_id'] as num?)?.toInt();
      final contact =
          contactId == null ? null : await backend.getContact(contactId);
      if (!mounted) return;
      await context.push(
        AppRoutes.createOrder,
        extra: CreateOrderArgs.fromAssistant(
          contact: contact,
          conversationId: widget.conversationId,
          draft: (
            title: draft['title'] as String,
            description: draft['description'] as String,
            address: draft['address'] as String,
            amount: (draft['total_amount'] as num?)?.toInt(),
          ),
        ),
      );
    } on Problem catch (error) {
      if (mounted) _notice(error.userMessage);
    } finally {
      if (mounted) setState(() => _contactBusy = false);
    }
  }

  void _load({bool force = false}) {
    if (!mounted) return;
    if (_loadingMessages) {
      _refreshQueued = true;
      _forceRefreshQueued = _forceRefreshQueued || force;
      return;
    }
    _loadingMessages = true;
    final backend = ref.read(backendProvider);
    if (force && backend is HttpBackend) {
      backend.invalidateMessagesCache(widget.conversationId);
    }
    final future = _loadLatest().whenComplete(() {
      _loadingMessages = false;
      if (_refreshQueued) {
        final force = _forceRefreshQueued;
        _refreshQueued = false;
        _forceRefreshQueued = false;
        scheduleMicrotask(() => _load(force: force));
      }
    });
    _future = future;
    future.then((messages) {
      if (messages.every(
          (message) => !['pending', 'sending'].contains(message.status))) {
        _sendStatusPoll?.cancel();
        _sendStatusPoll = null;
      }
      _handleRecipientErrors(messages);
    }).catchError((Object _) {});
    setState(() {});
  }

  Future<List<ChatMessage>> _loadLatest() async {
    final backend = ref.read(backendProvider);
    if (backend is HttpBackend) {
      final page = await backend.messagePage(widget.conversationId);
      _markRead(backend, page.messages);
      if (page.messages.isEmpty) {
        _olderMessages = const [];
        _nextBeforeId = null;
      } else if (_olderMessages.isEmpty && !_loadingOlder) {
        _nextBeforeId = page.nextBeforeId;
      } else if (page.messages.isNotEmpty) {
        final oldest = page.messages.first;
        final rolledOff = _latestMessages.where((message) =>
            message.createdAt.isBefore(oldest.createdAt) ||
            (message.createdAt == oldest.createdAt && message.id < oldest.id));
        _olderMessages = [..._olderMessages, ...rolledOff];
      }
      _latestMessages = page.messages;
    } else {
      _latestMessages = await backend.messagesFor(widget.conversationId);
    }
    return _loadedMessages;
  }

  void _markRead(HttpBackend backend, List<ChatMessage> messages) {
    if (!mounted || !_appActive || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final newestIncomingId = messages.fold(
        _lastReadIncomingId,
        (latest, message) => message.direction == 'in' && message.id > latest
            ? message.id
            : latest);
    if (newestIncomingId == _lastReadIncomingId) return;
    final previous = _lastReadIncomingId;
    _lastReadIncomingId = newestIncomingId;
    unawaited(
        backend.markChatRead(widget.conversationId).catchError((Object _) {
      if (_lastReadIncomingId == newestIncomingId)
        _lastReadIncomingId = previous;
    }));
  }

  List<ChatMessage> get _loadedMessages {
    final byId = {
      for (final message in _olderMessages) message.id: message,
      for (final message in _latestMessages) message.id: message,
    };
    return byId.values.toList()
      ..sort((a, b) {
        final byDate = a.createdAt.compareTo(b.createdAt);
        return byDate != 0 ? byDate : a.id.compareTo(b.id);
      });
  }

  Future<void> _loadOlder() async {
    final backend = ref.read(backendProvider);
    final before = _nextBeforeId;
    if (backend is! HttpBackend || before == null || _loadingOlder) return;
    setState(() => _loadingOlder = true);
    try {
      final page =
          await backend.messagePage(widget.conversationId, beforeId: before);
      if (!mounted || _latestMessages.isEmpty) return;
      final position = _scroll.hasClients ? _scroll.position : null;
      final previousExtent = position?.maxScrollExtent;
      final previousOffset = position?.pixels;
      setState(() {
        _olderMessages = [...page.messages, ..._olderMessages];
        _nextBeforeId = page.nextBeforeId;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_scroll.hasClients ||
            previousOffset == null ||
            previousExtent == null) return;
        final current = _scroll.position;
        current.jumpTo(
            (previousOffset + current.maxScrollExtent - previousExtent)
                .clamp(current.minScrollExtent, current.maxScrollExtent));
      });
    } on Problem catch (error) {
      _notice(error.userMessage);
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  void _handleRecipientErrors(List<ChatMessage> messages) {
    if (_recipientErrorDialogOpen) return;
    ChatMessage? failed;
    for (final message in messages.reversed) {
      if (message.sendErrorCode == 'recipient_not_registered' &&
          !_handledRecipientErrors.contains(message.id)) {
        failed = message;
        break;
      }
    }
    if (failed == null) return;
    _handledRecipientErrors.add(failed.id);
    _recipientErrorDialogOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final canEdit =
          ref.read(sessionControllerProvider).isAdmin && _contactId != null;
      final changeNumber = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(Icons.error_outline),
          title: const Text('Номер не зарегистрирован в WhatsApp'),
          content: Text(canEdit
              ? 'Wazzup отклонил первое сообщение. Проверьте номер клиента и измените его при необходимости.'
              : 'Wazzup отклонил первое сообщение. Попросите администратора проверить номер клиента.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Закрыть')),
            if (canEdit)
              FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('Изменить номер')),
          ],
        ),
      );
      _recipientErrorDialogOpen = false;
      if (changeNumber == true && mounted) await _editContactPhone();
    });
  }

  Future<void> _editContactPhone() async {
    final contactId = _contactId;
    if (contactId == null) return;
    try {
      final backend = ref.read(backendProvider);
      final contact = await backend.getContact(contactId);
      if (!mounted) return;
      final controller =
          TextEditingController(text: contact.primaryPhone ?? _phone);
      final formKey = GlobalKey<FormState>();
      final phone = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Изменить номер WhatsApp'),
          content: Form(
            key: formKey,
            child: PhoneField(
                controller: controller, label: 'Новый номер WhatsApp'),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.pop(dialogContext, controller.text.trim());
                  }
                },
                child: const Text('Сохранить')),
          ],
        ),
      );
      controller.dispose();
      if (phone == null || !mounted) return;
      await backend.saveContact(
          id: contact.id,
          displayName: contact.displayName,
          note: contact.note,
          phone: phone);
      if (!mounted) return;
      _notice('Номер клиента изменён');
      _loadTitle();
      _loadDialTarget();
    } on Problem catch (error) {
      if (mounted) _notice(error.userMessage);
    } catch (_) {
      if (mounted) _notice('Не удалось изменить номер. Попробуйте ещё раз.');
    }
  }

  void _refreshAfterSend() {
    _load();
    if (ref.read(backendProvider) is! HttpBackend) return;
    _sendStatusPoll?.cancel();
    var attempts = 0;
    _sendStatusPoll = Timer.periodic(const Duration(seconds: 1), (timer) {
      attempts++;
      if (!mounted || !_appActive || attempts >= 12) {
        timer.cancel();
        if (identical(_sendStatusPoll, timer)) _sendStatusPoll = null;
        return;
      }
      _load(force: true);
    });
  }

  Future<void> _sendText() async {
    if (_sending) return;
    final text = _input.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      final backend = ref.read(backendProvider);
      if (backend is HttpBackend) {
        await backend.sendMessage(
            conversationId: widget.conversationId,
            text: text,
            quotedMessageId: _reply?.id);
      } else {
        await backend.sendMessage(
            conversationId: widget.conversationId, text: text);
      }
      if (mounted)
        setState(() {
          if (_input.text.trim() == text) _input.clear();
          _reply = null;
        });
      _refreshAfterSend();
      _scrollBottom();
    } catch (e) {
      _notice('Сообщение не отправлено: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  Future<void> _pickImage(ImageSource source) async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    if (_sending) return;
    _setSending(true);
    try {
      final xfile = await ImagePicker()
          .pickImage(source: source, imageQuality: 80, maxWidth: 1920);
      if (xfile == null || !mounted) return;
      await backend.sendFile(
          conversationId: widget.conversationId, filePath: xfile.path);
      _refreshAfterSend();
      _scrollBottom();
    } catch (e) {
      _notice('Файл не отправлен: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickFile() async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    if (_sending) return;
    _setSending(true);
    try {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.any, withData: false);
      if (result == null ||
          result.files.isEmpty ||
          result.files.first.path == null ||
          !mounted) return;
      await backend.sendFile(
          conversationId: widget.conversationId,
          filePath: result.files.first.path!);
      _refreshAfterSend();
    } catch (e) {
      _notice('Файл не отправлен: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _showAttachSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _AttachSheet(
        onCamera: () {
          Navigator.pop(ctx);
          _pickImage(ImageSource.camera);
        },
        onGallery: () {
          Navigator.pop(ctx);
          _pickImage(ImageSource.gallery);
        },
        onFile: () {
          Navigator.pop(ctx);
          _pickFile();
        },
        onLocation: () {
          Navigator.pop(ctx);
          _shareLocation();
        },
        onContact: () {
          Navigator.pop(ctx);
          _shareContact();
        },
        onPoll: () {
          Navigator.pop(ctx);
          _createPoll();
        },
      ),
    );
  }

  void _notice(String message) {
    if (mounted)
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
  }

  void _setSending(bool value) {
    if (mounted) setState(() => _sending = value);
  }

  Future<void> _shareLocation() async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    setState(() => _sending = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled())
        throw Exception('Включите геолокацию телефона');
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied)
        permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever)
        throw Exception('Разрешите доступ к геолокации в настройках');
      final p = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 20)));
      if (!mounted) return;
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                  title: const Text('Отправить геопозицию?'),
                  content: Text(
                      '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('Отмена')),
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('Отправить'))
                  ]));
      if (ok == true) {
        await backend.sendLocationMessage(
            conversationId: widget.conversationId,
            latitude: p.latitude,
            longitude: p.longitude,
            name: 'Моя геопозиция');
        _refreshAfterSend();
      }
    } catch (e) {
      _notice('Геопозиция не отправлена: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _startVoice() async {
    if (_sending || _recording) return;
    _setSending(true);
    try {
      if (!await _recorder.hasPermission()) {
        _notice('Разрешите доступ к микрофону');
        return;
      }
      final opus = await _recorder.isEncoderSupported(AudioEncoder.opus);
      if (kIsWeb) {
        _voicePath = '';
      } else {
        final dir = await getTemporaryDirectory();
        _voicePath =
            '${dir.path}/voice_${DateTime.now().millisecondsSinceEpoch}.${opus ? 'ogg' : 'm4a'}';
      }
      await _recorder.start(
          RecordConfig(
              encoder: opus ? AudioEncoder.opus : AudioEncoder.aacLc,
              bitRate: 64000,
              sampleRate: 48000),
          path: _voicePath!);
      if (!mounted) {
        await _recorder.cancel();
        return;
      }
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _clock = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _seconds++);
        if (_seconds >= 300) _stopVoice();
      });
    } catch (e) {
      _voicePath = null;
      _notice('Не удалось начать запись: $e');
    } finally {
      _setSending(false);
    }
  }

  Future<void> _stopVoice({bool cancel = false}) async {
    if (_stoppingVoice || !_recording) return;
    _stoppingVoice = true;
    _clock?.cancel();
    try {
      final recordedPath = await _recorder.stop();
      if (recordedPath != null && recordedPath.isNotEmpty) {
        _voicePath = recordedPath;
      }
      if (!mounted) return;
      setState(() => _recording = false);
      if (cancel || _seconds < 1) {
        await _clearVoice();
      } else {
        await _sendVoice();
      }
    } catch (e) {
      _notice('Ошибка записи: $e');
      if (mounted) setState(() => _recording = false);
    } finally {
      _stoppingVoice = false;
    }
  }

  Future<void> _clearVoice() async {
    final path = _voicePath;
    _voicePath = null;
    if (!kIsWeb && path != null && await File(path).exists()) {
      await File(path).delete();
    }
    if (mounted) setState(() {});
  }

  Future<void> _sendVoice() async {
    if (_sending) return;
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend || _voicePath == null) return;
    setState(() => _sending = true);
    try {
      if (kIsWeb) {
        final bytes = await XFile(_voicePath!).readAsBytes();
        await backend.sendFileBytes(
            conversationId: widget.conversationId,
            bytes: bytes,
            fileName: 'voice_${DateTime.now().millisecondsSinceEpoch}.ogg',
            contentType: 'audio/ogg',
            voice: true);
      } else {
        await backend.sendFile(
            conversationId: widget.conversationId,
            filePath: _voicePath!,
            voice: true);
      }
      await _clearVoice();
      _refreshAfterSend();
      _scrollBottom();
    } catch (e) {
      _notice('Голосовое сохранено. Можно повторить отправку: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _messageActions(ChatMessage msg) async {
    if (msg.type == "call") return;
    final backend = ref.read(backendProvider);
    final action = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (c) => SafeArea(
                child: Wrap(children: [
              for (final option in [
                if (msg.deletedAt == null) (Icons.reply, 'Ответить', 'reply'),
                if (msg.deletedAt == null) (Icons.copy, 'Копировать', 'copy'),
                if (msg.deletedAt == null && backend is HttpBackend)
                  (Icons.forward, 'Переслать', 'forward'),
                if (backend is HttpBackend)
                  (Icons.delete_outline, 'Удалить у меня', 'hide'),
                if (backend is HttpBackend && msg.canRetry)
                  (Icons.refresh, 'Повторить отправку', 'retry'),
                if (backend is HttpBackend && msg.canEdit)
                  (Icons.edit_outlined, 'Редактировать', 'edit'),
                if (backend is HttpBackend && msg.canDelete)
                  (Icons.delete_outline, 'Удалить у всех', 'delete')
              ])
                ListTile(
                    leading: Icon(option.$1),
                    title: Text(option.$2),
                    onTap: () => Navigator.pop(c, option.$3)),
            ])));
    if (!mounted || action == null) return;
    if (action == 'reply') {
      _replyToMessage(msg);
      return;
    }
    if (action == 'copy') {
      await Clipboard.setData(ClipboardData(
          text: msg.text.isEmpty ? msg.mediaUrl ?? '' : msg.text));
      _notice('Скопировано');
      return;
    }
    if (action == 'forward') {
      await _forward(msg);
      return;
    }
    String? text;
    if (action == 'edit') {
      final controller = TextEditingController(text: msg.text);
      text = await showDialog<String>(
          context: context,
          builder: (c) => AlertDialog(
                  title: const Text('Редактировать сообщение'),
                  content: TextField(
                      controller: controller, minLines: 2, maxLines: 6),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: const Text('Отмена')),
                    FilledButton(
                        onPressed: () =>
                            Navigator.pop(c, controller.text.trim()),
                        child: const Text('Сохранить'))
                  ]));
      controller.dispose();
      if (text == null || text.isEmpty) return;
    } else if (action != 'retry') {
      final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
                  title: Text(
                      action == 'hide' ? 'Удалить у меня?' : 'Удалить у всех?'),
                  content: Text(action == 'hide'
                      ? 'Сообщение будет скрыто только для вашего аккаунта CRM.'
                      : 'Сообщение будет удалено у собеседника. Отменить действие нельзя.'),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c, false),
                        child: const Text('Отмена')),
                    FilledButton(
                        onPressed: () => Navigator.pop(c, true),
                        child: const Text('Удалить'))
                  ]));
      if (ok != true) return;
    }
    if (backend is! HttpBackend) return;
    try {
      await backend.messageAction(widget.conversationId, msg.id, action,
          text: text);
      _notice(action == 'hide'
          ? 'Сообщение удалено у вас'
          : 'Запрос принят. Ожидаем подтверждение WhatsApp.');
      _load();
    } catch (e) {
      _notice('Действие не выполнено: $e');
    }
  }

  void _replyToMessage(ChatMessage msg) {
    if (msg.deletedAt != null || msg.type == 'call') return;
    setState(() => _reply = msg);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _inputFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    _clock?.cancel();
    _sendStatusPoll?.cancel();
    _recorder.dispose();
    _input.dispose();
    _inputFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (state != AppLifecycleState.resumed && _recording)
      _stopVoice(cancel: true);
    if (state == AppLifecycleState.resumed) _load(force: true);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(backendChangesProvider, (_, next) {
      if (next.hasValue &&
          _appActive &&
          ModalRoute.of(context)?.isCurrent != false) {
        _load();
        _loadTitle();
      }
    });
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final hasDraft = _input.text.trim().isNotEmpty;
    final composerBottomSpacing = wide ? 24.0 : 22.0;
    return Scaffold(
      backgroundColor: chatChrome,
      appBar: AppBar(
          backgroundColor: chatChrome,
          foregroundColor: chatInk,
          toolbarHeight: 60,
          automaticallyImplyLeading: !wide,
          shape: const Border(bottom: BorderSide(color: chatLine)),
          title: InkWell(
              onTap:
                  _contactBusy || !ref.watch(sessionControllerProvider).isAdmin
                      ? null
                      : () => _openClient(),
              borderRadius: BorderRadius.circular(12),
              child: Row(children: [
                CircleAvatar(
                    radius: 19,
                    backgroundColor: chatAccent,
                    backgroundImage: _avatarUrl.isNotEmpty
                        ? CachedNetworkImageProvider(_avatarUrl)
                        : null,
                    child: _avatarUrl.isEmpty
                        ? Icon(_isGroup ? Icons.group : Icons.person,
                            color: Colors.white)
                        : null),
                const SizedBox(width: 10),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(_title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                      Text(
                          _connectionState == 'notAuthorized'
                              ? 'WhatsApp отключён'
                              : _phone.isEmpty
                                  ? 'Переписка в WhatsApp'
                                  : _phone,
                          style:
                              const TextStyle(fontSize: 12, color: chatMuted)),
                    ])),
              ])),
          actions: [
            if (!_isGroup)
              IconButton(
                  tooltip: 'Позвонить через Zoiper',
                  icon: _callBusy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.call_outlined),
                  onPressed: _callBusy ? null : _callClient),
            if (ref.watch(sessionControllerProvider).isAdmin &&
                ref.watch(backendProvider) is HttpBackend &&
                !_isGroup)
              IconButton(
                tooltip: 'Черновик заказа из переписки',
                icon: _contactBusy
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.auto_awesome_outlined),
                onPressed: _contactBusy ? null : _draftOrder,
              ),
            if (ref.watch(sessionControllerProvider).isAdmin)
              IconButton(
                  tooltip: 'Создать заказ',
                  icon: const Icon(Icons.add),
                  onPressed: _contactBusy
                      ? null
                      : () => _openClient(createOrder: true))
          ]),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ChatWallpaper(
                child: FutureBuilder<List<ChatMessage>>(
                  future: _future,
                  builder: (_, snap) {
                    final list = _loadedMessages;
                    if (list.isEmpty &&
                        !snap.hasData &&
                        snap.connectionState != ConnectionState.done)
                      return const AppLoader();
                    if (list.isEmpty && snap.hasError)
                      return Center(
                          child: TextButton(
                              onPressed: () => _load(force: true),
                              child: const Text(
                                  'Не удалось загрузить чат. Повторить')));
                    if (list.isEmpty)
                      return const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.sentiment_dissatisfied_outlined,
                                size: 48, color: chatMuted),
                            SizedBox(height: 12),
                            Text(
                              'Тут пока ничего нет',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: chatInk, fontSize: 16),
                            ),
                          ],
                        ),
                      );
                    if (list.last.id != _lastMessageId) {
                      final nearBottom = !_scroll.hasClients ||
                          _scroll.position.extentAfter < 100;
                      if (_lastMessageId == null || nearBottom) {
                        _scrollBottom();
                      } else {
                        _showNewMessages = true;
                      }
                      _lastMessageId = list.last.id;
                    }
                    return Column(children: [
                      if (_nextBeforeId != null)
                        TextButton(
                          onPressed: _loadingOlder ? null : _loadOlder,
                          child: Text(_loadingOlder
                              ? 'Загрузка истории…'
                              : 'Загрузить предыдущие сообщения'),
                        ),
                      Expanded(
                          child: ListView.builder(
                        controller: _scroll,
                        padding: EdgeInsets.symmetric(
                            horizontal: wide ? 40 : 10, vertical: 16),
                        itemCount: list.length,
                        itemBuilder: (_, i) => Column(children: [
                          if (i == 0 ||
                              DateFormat('yyyyMMdd').format(
                                      bishkekTime(list[i - 1].createdAt)) !=
                                  DateFormat('yyyyMMdd')
                                      .format(bishkekTime(list[i].createdAt)))
                            _ChatDateLabel(date: list[i].createdAt),
                          _SwipeToReply(
                            key: ValueKey(list[i].id),
                            onLongPress: () => _messageActions(list[i]),
                            onReply: list[i].deletedAt == null &&
                                    list[i].type != 'call'
                                ? () => _replyToMessage(list[i])
                                : null,
                            child: _MessageBubble(
                              msg: list[i],
                              grouped: i > 0 &&
                                  list[i - 1].direction == list[i].direction &&
                                  list[i - 1].senderName ==
                                      list[i].senderName &&
                                  list[i - 1].type != 'call' &&
                                  list[i]
                                          .createdAt
                                          .difference(list[i - 1].createdAt) <
                                      const Duration(minutes: 3),
                            ),
                          ),
                        ]),
                      )),
                      if (_showNewMessages)
                        TextButton.icon(
                            onPressed: () {
                              setState(() => _showNewMessages = false);
                              _scrollBottom();
                            },
                            icon: const Icon(Icons.arrow_downward_rounded),
                            label: const Text('Новые сообщения'))
                    ]);
                  },
                ),
              ),
            ),
            const Divider(height: 1, color: chatLine),
            if (_reply != null)
              ListTile(
                  dense: true,
                  leading: const Icon(Icons.reply),
                  title: const Text('Ответ на сообщение'),
                  subtitle: Text(
                      _reply!.text.isEmpty ? '[${_reply!.type}]' : _reply!.text,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                      onPressed: () => setState(() => _reply = null),
                      icon: const Icon(Icons.close))),
            if (_recording || _voicePath != null)
              SafeArea(
                  top: false,
                  minimum: EdgeInsets.only(bottom: composerBottomSpacing),
                  child: Row(children: [
                    IconButton(
                        tooltip: 'Отменить',
                        onPressed: _sending
                            ? null
                            : () {
                                if (_recording) {
                                  _stopVoice(cancel: true);
                                } else {
                                  _clearVoice();
                                }
                              },
                        icon: const Icon(Icons.delete_outline)),
                    Expanded(
                        child: Text(_recording
                            ? '● Запись ${_seconds ~/ 60}:${(_seconds % 60).toString().padLeft(2, '0')}'
                            : 'Голосовое сохранено')),
                    IconButton(
                        tooltip: 'Отправить голосовое',
                        onPressed: _sending
                            ? null
                            : () {
                                if (_recording) {
                                  _stopVoice();
                                } else {
                                  _sendVoice();
                                }
                              },
                        icon: const Icon(Icons.send))
                  ]))
            else
              SafeArea(
                top: false,
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      wide ? 24 : 6, 8, wide ? 24 : 6, composerBottomSpacing),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      IconButton(
                        onPressed: _sending ? null : _showAttachSheet,
                        color: chatAccent,
                        icon: const Icon(Icons.attach_file_rounded),
                        tooltip: 'Прикрепить',
                      ),
                      Expanded(
                        child: TextField(
                          controller: _input,
                          focusNode: _inputFocus,
                          onChanged: (_) => setState(() {}),
                          maxLines: 4,
                          minLines: 1,
                          decoration: InputDecoration(
                              hintText: 'Введите сообщение …',
                              filled: true,
                              fillColor: Colors.white,
                              hintStyle: const TextStyle(
                                  color: chatMuted, fontSize: 14),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 12),
                              enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  borderSide:
                                      const BorderSide(color: chatLine)),
                              focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(18),
                                  borderSide:
                                      const BorderSide(color: chatAccent))),
                          onSubmitted: (_) => _sendText(),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton.filled(
                        style: IconButton.styleFrom(
                          backgroundColor: chatAccent,
                          foregroundColor: Colors.white,
                        ),
                        tooltip: !hasDraft ? 'Записать голосовое' : 'Отправить',
                        onPressed: _sending
                            ? null
                            : !hasDraft
                                ? _startVoice
                                : _sendText,
                        icon: _sending
                            ? const _SendingShimmerIcon()
                            : Icon(!hasDraft ? Icons.mic_none : Icons.send),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SendingShimmerIcon extends StatefulWidget {
  const _SendingShimmerIcon();

  @override
  State<_SendingShimmerIcon> createState() => _SendingShimmerIconState();
}

class _SendingShimmerIconState extends State<_SendingShimmerIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, child) {
        final center = -2.0 + (_controller.value * 4.0);
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment(center - 1, 0),
            end: Alignment(center + 1, 0),
            colors: const [
              Color(0xffaaaaaa),
              Color(0xffaaaaaa),
              Color(0xffffffff),
              Color(0xffaaaaaa),
              Color(0xffaaaaaa),
            ],
            stops: const [0, .34, .5, .66, 1],
          ).createShader(bounds),
          child: child,
        );
      },
      child: const Icon(Icons.send),
    );
  }
}

class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({
    super.key,
    required this.child,
    required this.onLongPress,
    this.onReply,
  });

  final Widget child;
  final VoidCallback onLongPress;
  final VoidCallback? onReply;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const _triggerDistance = 52.0;
  static const _maxDistance = 72.0;

  double _offset = 0;
  bool _dragging = false;

  void _update(DragUpdateDetails details) {
    final next = (_offset + details.delta.dx).clamp(0.0, _maxDistance);
    if (next != _offset) setState(() => _offset = next);
  }

  void _finish() {
    final shouldReply = _offset >= _triggerDistance;
    setState(() {
      _dragging = false;
      _offset = 0;
    });
    if (shouldReply) {
      HapticFeedback.selectionClick();
      widget.onReply?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_offset / _triggerDistance).clamp(0.0, 1.0);
    return Stack(
      alignment: Alignment.centerLeft,
      children: [
        if (widget.onReply != null)
          Positioned(
            left: 14,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.75 + progress * 0.25,
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withOpacity(0.12),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.reply_rounded,
                      size: 22, color: AppColors.primary),
                ),
              ),
            ),
          ),
        AnimatedContainer(
          duration:
              _dragging ? Duration.zero : const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(_offset, 0, 0),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onLongPress: widget.onLongPress,
            onHorizontalDragStart: widget.onReply == null
                ? null
                : (_) => setState(() => _dragging = true),
            onHorizontalDragUpdate: widget.onReply == null ? null : _update,
            onHorizontalDragEnd:
                widget.onReply == null ? null : (_) => _finish(),
            onHorizontalDragCancel: widget.onReply == null ? null : _finish,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _AttachSheet extends StatelessWidget {
  const _AttachSheet(
      {required this.onCamera,
      required this.onGallery,
      required this.onFile,
      required this.onLocation,
      required this.onContact,
      required this.onPoll});
  final VoidCallback onCamera, onGallery, onFile, onLocation;
  final VoidCallback onContact, onPoll;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      minimum: const EdgeInsets.all(12),
      child: Center(
        heightFactor: 1,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(24),
            boxShadow: const [
              BoxShadow(
                color: Color(0x26000000),
                blurRadius: 24,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 3,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.12,
            children: [
              _AttachButton(
                  icon: Icons.photo_camera,
                  label: 'Камера',
                  color: AppColors.primary,
                  onTap: onCamera),
              _AttachButton(
                  icon: Icons.image,
                  label: 'Галерея',
                  color: Colors.deepPurple,
                  onTap: onGallery),
              _AttachButton(
                  icon: Icons.description,
                  label: 'Файл',
                  color: Colors.teal,
                  onTap: onFile),
              _AttachButton(
                  icon: Icons.location_on,
                  label: 'Локация',
                  color: Colors.orange,
                  onTap: onLocation),
              _AttachButton(
                  icon: Icons.person,
                  label: 'Контакт',
                  color: Colors.indigo,
                  onTap: onContact),
              _AttachButton(
                  icon: Icons.poll_outlined,
                  label: 'Опрос',
                  color: Colors.green,
                  onTap: onPoll),
            ],
          ),
        ),
      ),
    );
  }
}

class _AttachButton extends StatelessWidget {
  const _AttachButton(
      {required this.icon,
      required this.label,
      required this.color,
      required this.onTap});
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                  color: color.withOpacity(0.15), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 26),
            ),
            const SizedBox(height: 7),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _ChatDateLabel extends StatelessWidget {
  const _ChatDateLabel({required this.date});

  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final local = bishkekTime(date);
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: chatLine),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          DateUtils.isSameDay(local, bishkekNow())
              ? 'Сегодня'
              : DateFormat('dd.MM.yyyy').format(local),
          style: const TextStyle(
              color: chatMuted, fontSize: 11, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.msg, required this.grouped});
  final ChatMessage msg;
  final bool grouped;

  @override
  Widget build(BuildContext context) {
    if (msg.type == 'call') {
      final missed = msg.callStatus != 'answered';
      return Center(
          child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
            color: AppColors.surface2, borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(missed ? Icons.phone_missed : Icons.call_received,
              size: 20, color: missed ? AppColors.danger : AppColors.primary),
          const SizedBox(width: 8),
          Flexible(
              child: Text(msg.text,
                  style: TextStyle(
                      color: missed ? AppColors.danger : AppColors.ink))),
          const SizedBox(width: 10),
          Text(DateFormat('HH:mm').format(bishkekTime(msg.createdAt)),
              style:
                  const TextStyle(fontSize: 11, color: AppColors.inkTertiary)),
        ]),
      ));
    }
    final isMine = msg.direction == 'out';
    final content = _buildContent(context, isMine);
    final timeAndStatus = Row(mainAxisSize: MainAxisSize.min, children: [
      Text(
        '${msg.editedAt != null ? 'изменено · ' : ''}${DateFormat('HH:mm').format(bishkekTime(msg.createdAt))}',
        style: const TextStyle(color: chatMuted, fontSize: 10),
      ),
      if (isMine) ...[
        const SizedBox(width: 4),
        Icon(_statusIcon(msg.status),
            size: 14,
            color: msg.status == 'read' ? const Color(0xff167aa3) : chatMuted),
      ],
    ]);
    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: EdgeInsets.only(top: grouped ? 2 : 7, bottom: 1),
        padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width >= 850
                ? 440
                : MediaQuery.of(context).size.width * 0.82),
        decoration: BoxDecoration(
          color: isMine ? chatOutgoing : Colors.white,
          border: Border.all(color: chatLine),
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(!isMine && !grouped ? 4 : 13),
            topRight: Radius.circular(isMine && !grouped ? 4 : 13),
            bottomLeft: const Radius.circular(13),
            bottomRight: const Radius.circular(13),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (msg.quotedText != null && msg.deletedAt == null)
              Container(
                  padding: const EdgeInsets.all(8),
                  margin: const EdgeInsets.only(bottom: 6),
                  decoration: BoxDecoration(
                      border: Border(
                          left:
                              BorderSide(color: AppColors.primary, width: 3))),
                  child: Text(msg.quotedText!,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: const Color(0xff777777)))),
            Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                child: content),
            if (msg.sendError != null ||
                msg.status == 'failed' ||
                msg.status == 'unknown')
              Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                      msg.sendError ??
                          (msg.status == 'failed'
                              ? 'Не удалось отправить'
                              : 'Отправка не подтверждена'),
                      style: TextStyle(fontSize: 11, color: Colors.red))),
            if (msg.actionState != null && msg.actionState != 'confirmed')
              Text(
                  switch (msg.actionState) {
                    'failed' => 'Изменение не выполнено',
                    'unknown' => 'Результат изменения неизвестен',
                    _ => 'Ожидаем подтверждение изменения'
                  },
                  style:
                      TextStyle(fontSize: 11, color: const Color(0xff888888))),
            const SizedBox(height: 4),
            if (isMine && msg.senderName?.trim().isNotEmpty == true)
              SizedBox(
                width: (MediaQuery.sizeOf(context).width * .58)
                    .clamp(220.0, 300.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'Отправил: ${msg.senderName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Color(0xff888888),
                            fontSize: 11,
                            fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(width: 16),
                    timeAndStatus,
                  ],
                ),
              )
            else
              Row(mainAxisSize: MainAxisSize.min, children: [timeAndStatus]),
          ],
        ),
      ),
    );
  }

  IconData _statusIcon(String s) {
    if (s == 'read') return Icons.done_all;
    if (s == 'delivered') return Icons.done_all;
    if (s == 'sent') return Icons.done;
    if (s == 'pending' || s == 'sending') return Icons.schedule;
    if (s == 'failed') return Icons.error_outline;
    return Icons.help_outline;
  }

  Widget _buildContent(BuildContext context, bool isMine) {
    const color = chatInk;
    if (msg.type == 'poll' && msg.deletedAt == null)
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Опрос',
            style: TextStyle(color: color.withOpacity(.7), fontSize: 12)),
        Text(msg.text,
            style: TextStyle(color: color, fontWeight: FontWeight.w700)),
        for (final option in msg.pollOptions)
          Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.radio_button_unchecked, color: color, size: 18),
                const SizedBox(width: 8),
                Flexible(child: Text(option, style: TextStyle(color: color)))
              ])),
        const SizedBox(height: 8),
        Text('Ответы принимаются в WhatsApp',
            style: TextStyle(color: color.withOpacity(.7), fontSize: 11))
      ]);
    if (msg.deletedAt != null)
      return Text('Сообщение удалено',
          style: TextStyle(color: color, fontStyle: FontStyle.italic));
    if (msg.type == 'image' && msg.mediaUrl != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
              onTap: () => PhotoViewer.open(context, [msg.mediaUrl!]),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: CachedNetworkImage(
                  imageUrl: msg.mediaUrl!,
                  width: 240,
                  fit: BoxFit.cover,
                  placeholder: (_, __) => const SizedBox(
                      width: 240,
                      height: 160,
                      child: Center(child: CircularProgressIndicator())),
                  errorWidget: (_, __, ___) => const SizedBox(
                      width: 240,
                      height: 100,
                      child: Center(child: Icon(Icons.broken_image))),
                ),
              )),
          if (msg.text.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(msg.text, style: TextStyle(color: color)),
          ],
        ],
      );
    }
    if (msg.type == 'location' && msg.isLocation) {
      final url =
          'https://www.google.com/maps/search/?api=1&query=${msg.latitude},${msg.longitude}';
      return InkWell(
        onTap: () =>
            launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.all(10),
          width: 240,
          decoration: BoxDecoration(
            color:
                (isMine ? Colors.white : AppColors.primary).withOpacity(0.15),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.place,
                  color: isMine ? Colors.white : AppColors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        msg.locationName?.isNotEmpty == true
                            ? msg.locationName!
                            : 'Геолокация',
                        style: TextStyle(
                            color: color, fontWeight: FontWeight.w800)),
                    Text(
                        '${msg.latitude!.toStringAsFixed(5)}, ${msg.longitude!.toStringAsFixed(5)}',
                        style: TextStyle(
                            color: color.withOpacity(0.7), fontSize: 11)),
                    const SizedBox(height: 4),
                    Text('Открыть в картах →',
                        style: TextStyle(
                            color: isMine ? Colors.white : AppColors.primary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    if ((msg.type == 'audio' || msg.type == 'voice') && msg.mediaUrl != null) {
      return AudioMessagePlayer(
          key: ValueKey(msg.id),
          url: msg.mediaUrl!,
          color: color,
          durationMs: msg.durationMs);
    }
    if ((msg.type == 'document' || msg.type == 'video') &&
        msg.mediaUrl != null) {
      return _MediaTile(
        icon: msg.type == 'video' ? Icons.play_circle : Icons.insert_drive_file,
        title: msg.fileName ?? (msg.type == 'video' ? 'Видео' : 'Документ'),
        subtitle:
            msg.sizeBytes != null ? _formatBytes(msg.sizeBytes!) : 'Открыть',
        color: color,
        onTap: () => launchUrl(Uri.parse(msg.mediaUrl!),
            mode: LaunchMode.externalApplication),
      );
    }
    final label = switch (msg.type) {
      'image' => 'Изображение недоступно',
      'audio' || 'voice' => 'Аудио недоступно',
      'video' => 'Видео недоступно',
      'document' => 'Документ недоступен',
      'location' => 'Координаты недоступны',
      _ => 'Формат сообщения не поддерживается',
    };
    return Text(msg.text.isEmpty ? label : msg.text,
        style: TextStyle(color: color));
  }

  String _formatBytes(int b) {
    if (b < 1024) return '$b Б';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} КБ';
    return '${(b / 1024 / 1024).toStringAsFixed(1)} МБ';
  }
}

class _MediaTile extends StatelessWidget {
  const _MediaTile(
      {required this.icon,
      required this.title,
      required this.subtitle,
      required this.color,
      required this.onTap});
  final IconData icon;
  final String title;
  final String subtitle;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 8),
          Flexible(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: color, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(subtitle,
                  style:
                      TextStyle(color: color.withOpacity(0.7), fontSize: 11)),
            ],
          )),
        ],
      ),
    );
  }
}
