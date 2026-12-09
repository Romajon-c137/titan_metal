import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../app/router.dart';
import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/errors/problem.dart';
import '../../core/time/bishkek_time.dart';
import '../chats/chat_appearance.dart';
import 'assistant_markdown.dart';

class AssistantChatScreen extends ConsumerStatefulWidget {
  const AssistantChatScreen({super.key});

  @override
  ConsumerState<AssistantChatScreen> createState() =>
      _AssistantChatScreenState();
}

class _AssistantChatScreenState extends ConsumerState<AssistantChatScreen> {
  static const _accent = Color(0xff4d498f);
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _recorder = AudioRecorder();
  final _clockFormat = DateFormat('HH:mm');
  List<Map<String, dynamic>> _messages = [];
  Uint8List? _voice;
  Timer? _timer;
  String? _error;
  int? _revision;
  int _seconds = 0;
  bool _busy = false;
  bool _sending = false;
  bool _recording = false;

  HttpBackend get _backend => ref.read(backendProvider) as HttpBackend;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _recorder.dispose();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _showHistory(Map<String, dynamic> data) {
    setState(() {
      _messages = (data['messages'] as List).cast<Map<String, dynamic>>();
      _revision = data['revision'] as int;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _fail(Object error, String fallback) {
    if (mounted) {
      setState(() => _error = error is Problem ? error.userMessage : fallback);
    }
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = await _backend.assistantChat();
      if (mounted) _showHistory(data);
    } catch (error) {
      _fail(error, 'Не удалось загрузить переписку');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _send() async {
    final revision = _revision;
    final voice = _voice;
    final text = _input.text.trim();
    if (_busy ||
        _recording ||
        revision == null ||
        (voice == null && text.isEmpty)) return;
    setState(() {
      _sending = _busy = true;
      _error = null;
    });
    try {
      final result = await _backend.sendAssistantMessage(revision,
          text: voice == null ? text : null, audio: voice);
      if (!mounted) return;
      if (voice == null) _input.clear();
      _voice = null;
      _showHistory(result);
    } catch (error) {
      if (error is Problem && error.status == 409 && mounted) await _load();
      _fail(error, 'Не удалось отправить сообщение');
    } finally {
      if (mounted) setState(() => _sending = _busy = false);
    }
  }

  Future<void> _startVoice() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await _recorder.hasPermission()) {
        _fail(StateError('microphone'), 'Разрешите доступ к микрофону');
        return;
      }
      if (!mounted) return;
      final path = kIsWeb
          ? ''
          : '${(await getTemporaryDirectory()).path}/assistant_${DateTime.now().microsecondsSinceEpoch}.wav';
      if (!mounted) return;
      await _recorder.start(
        const RecordConfig(
            encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1),
        path: path,
      );
      if (!mounted) return;
      setState(() {
        _recording = true;
        _seconds = 0;
      });
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        setState(() => _seconds++);
        if (_seconds >= 60) _stopVoice();
      });
    } catch (error) {
      _fail(error, 'Не удалось начать запись');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _stopVoice({bool cancel = false}) async {
    if (!_recording || _busy) return;
    _timer?.cancel();
    setState(() => _busy = true);
    try {
      if (cancel) {
        await _recorder.cancel();
      } else {
        final path = await _recorder.stop();
        if (path != null) {
          try {
            final bytes = await XFile(path).readAsBytes();
            if (mounted && bytes.length > 44) _voice = bytes;
          } finally {
            if (!kIsWeb) await File(path).delete();
          }
        }
        if (_voice == null)
          _fail(StateError('empty'), 'Запись слишком короткая');
      }
    } catch (error) {
      _fail(error, 'Не удалось сохранить запись');
    } finally {
      if (mounted) {
        setState(() {
          _recording = false;
          _busy = false;
        });
      }
    }
    if (mounted && _voice != null) await _send();
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Очистить чат?'),
        content: const Text('Переписка и память ИИ в этом чате будут удалены.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Очистить')),
        ],
      ),
    );
    if (confirmed != true || !mounted || _busy) return;
    setState(() => _busy = true);
    try {
      await _backend.clearAssistantChat();
      if (!mounted) return;
      _input.clear();
      setState(() {
        _voice = null;
        _messages = [];
        _revision = null;
      });
      await _load();
    } catch (error) {
      _fail(error, 'Не удалось очистить переписку');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _bubble(Map<String, dynamic> message) {
    final mine = message['role'] == 'user';
    final time = DateTime.tryParse(message['created_at'] as String? ?? '');
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: FractionallySizedBox(
        widthFactor: .86,
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(14, 9, 12, 7),
            decoration: BoxDecoration(
              color: mine ? const Color(0xffe3e1fa) : Colors.white,
              borderRadius: BorderRadius.circular(16).copyWith(
                bottomLeft: mine ? null : const Radius.circular(4),
                bottomRight: mine ? const Radius.circular(4) : null,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message['voice'] == true)
                  const Text('🎙 Голосовое · Расшифровка',
                      style: TextStyle(color: _accent, fontSize: 12)),
                if (mine)
                  SelectableText(message['text'] as String,
                      style: const TextStyle(
                          color: Color(0xff262442), fontSize: 15))
                else
                  AssistantMarkdown(message['text'] as String,
                      style: const TextStyle(
                          color: Color(0xff262442), fontSize: 15)),
                if (time != null)
                  Text(_clockFormat.format(bishkekTime(time)),
                      style: const TextStyle(color: _accent, fontSize: 11)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canSend = !_busy && _revision != null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('ИИ-помощник'),
        actions: [
          IconButton(
              tooltip: 'Отчёты',
              icon: const Icon(Icons.analytics_outlined),
              onPressed: _recording
                  ? null
                  : () => context.push(AppRoutes.assistantReports)),
          IconButton(
              tooltip: 'Очистить чат',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed:
                  !canSend || _recording || _messages.isEmpty ? null : _clear),
        ],
      ),
      body: ChatWallpaper(
        background: const Color(0xffeeedf8),
        pattern: const Color(0xffdfddf2),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850),
            child: Column(
              children: [
                Expanded(
                  child: _messages.isEmpty
                      ? Center(
                          child: _busy && !_sending
                              ? const CircularProgressIndicator()
                              : const Text('🙁 Тут пока ничего нет'))
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(12, 16, 12, 4),
                          itemCount: _messages.length,
                          itemBuilder: (_, index) => _bubble(_messages[index]),
                        ),
                ),
                if (_sending) ...[
                  const LinearProgressIndicator(color: _accent),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(_voice == null
                        ? 'ИИ отвечает…'
                        : 'ИИ обрабатывает голосовое…'),
                  ),
                ],
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      Expanded(
                          child: Text(_error!,
                              style: TextStyle(
                                  color: Theme.of(context).colorScheme.error))),
                      if (_revision == null)
                        TextButton(
                            onPressed: _busy ? null : _load,
                            child: const Text('Повторить')),
                    ]),
                  ),
                SafeArea(
                  top: false,
                  minimum: const EdgeInsets.fromLTRB(10, 8, 10, 22),
                  child: _recording || _voice != null
                      ? Row(children: [
                          IconButton(
                            tooltip: 'Отменить запись',
                            onPressed: _busy
                                ? null
                                : () {
                                    if (_recording) {
                                      _stopVoice(cancel: true);
                                    } else {
                                      setState(() => _voice = null);
                                    }
                                  },
                            icon: const Icon(Icons.delete_outline),
                          ),
                          Expanded(
                              child: Text(_recording
                                  ? '● Запись  ${_seconds ~/ 60}:${(_seconds % 60).toString().padLeft(2, '0')}'
                                  : 'Голосовое готово к отправке')),
                          IconButton.filled(
                            tooltip: 'Отправить голосовое',
                            onPressed: !canSend
                                ? null
                                : () => _recording ? _stopVoice() : _send(),
                            icon: const Icon(Icons.send_rounded),
                          ),
                        ])
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                              Expanded(
                                child: TextField(
                                  controller: _input,
                                  enabled: canSend,
                                  minLines: 1,
                                  maxLines: 4,
                                  maxLength: 2000,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    hintText: 'Сообщение ИИ…',
                                    counterText: '',
                                    filled: true,
                                    fillColor: Colors.white,
                                    contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 16, vertical: 12),
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(22),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton.filled(
                                style: IconButton.styleFrom(
                                    backgroundColor: _accent),
                                tooltip: _input.text.trim().isEmpty
                                    ? 'Записать голосовое'
                                    : 'Отправить',
                                onPressed: !canSend
                                    ? null
                                    : _input.text.trim().isEmpty
                                        ? _startVoice
                                        : _send,
                                icon: Icon(_input.text.trim().isEmpty
                                    ? Icons.mic
                                    : Icons.send_rounded),
                              ),
                            ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
