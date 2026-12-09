import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/models/models.dart';
import '../../core/time/bishkek_time.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/client_avatar.dart';
import '../../design_system/widgets/staff_avatar.dart';
import 'call_recording_player.dart';
import '../chats/chat_section_switcher.dart';

class CallsScreen extends ConsumerStatefulWidget {
  const CallsScreen({super.key});

  @override
  ConsumerState<CallsScreen> createState() => _CallsScreenState();
}

class _CallsScreenState extends ConsumerState<CallsScreen> {
  final _search = TextEditingController();
  bool _searchVisible = false;
  Timer? _debounce;
  String _direction = 'all', _status = 'all';
  DateTime _from = bishkekNow().subtract(const Duration(days: 6));
  DateTime _to = bishkekNow();
  Future<List<CallRecord>>? _future;
  CallRecord? _playingCall;
  String? _recordingUrl;
  int _recordingRequest = 0;

  @override
  void initState() {
    super.initState();
    _load();
    _search.addListener(() {
      _debounce?.cancel();
      _debounce = Timer(const Duration(milliseconds: 450), _load);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _load({bool force = false}) {
    if (!mounted) return;
    final backend = ref.read(backendProvider);
    if (force && backend is HttpBackend) backend.invalidateCallsCache();
    setState(() {
      _future = backend.calls(
          query: _search.text.trim(),
          direction: _direction,
          status: _status,
          from: _from,
          to: _to);
    });
  }

  Future<void> _play(CallRecord call) async {
    final request = ++_recordingRequest;
    setState(() {
      _playingCall = call;
      _recordingUrl = null;
    });
    try {
      final url = await ref.read(backendProvider).callRecordingUrl(call.id);
      if (!mounted || request != _recordingRequest) return;
      setState(() => _recordingUrl = url);
    } catch (_) {
      if (mounted && request == _recordingRequest) {
        setState(() => _playingCall = null);
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть запись звонка')));
      }
    }
  }

  Future<void> _filters() async {
    var from = _from;
    var to = _to;
    var status = _status;
    final apply = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (context) => StatefulBuilder(builder: (context, setSheet) {
              Future<void> pick(bool isFrom) async {
                final picked = await showDatePicker(
                    context: context,
                    initialDate: isFrom ? from : to,
                    firstDate: DateTime(2020),
                    lastDate: bishkekNow());
                if (picked != null) {
                  setSheet(() => isFrom ? from = picked : to = picked);
                }
              }

              return SafeArea(
                  child: Padding(
                      padding: EdgeInsets.fromLTRB(20, 20, 20,
                          20 + MediaQuery.viewInsetsOf(context).bottom),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Row(children: [
                          Text('Фильтры',
                              style: Theme.of(context).textTheme.titleLarge),
                          const Spacer(),
                          IconButton(
                              onPressed: () => Navigator.pop(context, false),
                              icon: const Icon(Icons.close))
                        ]),
                        const SizedBox(height: 12),
                        Row(children: [
                          Expanded(
                              child: OutlinedButton.icon(
                                  onPressed: () => pick(true),
                                  icon:
                                      const Icon(Icons.calendar_today_outlined),
                                  label: Text(
                                      DateFormat('dd.MM.yyyy').format(from)))),
                          const SizedBox(width: 10),
                          Expanded(
                              child: OutlinedButton.icon(
                                  onPressed: () => pick(false),
                                  icon: const Icon(Icons.event_outlined),
                                  label: Text(
                                      DateFormat('dd.MM.yyyy').format(to))))
                        ]),
                        const SizedBox(height: 14),
                        DropdownButtonFormField<String>(
                            value: status,
                            decoration: const InputDecoration(
                                labelText: 'Результат звонка'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'all', child: Text('Все результаты')),
                              DropdownMenuItem(
                                  value: 'answered', child: Text('Отвеченные')),
                              DropdownMenuItem(
                                  value: 'missed', child: Text('Пропущенные')),
                              DropdownMenuItem(
                                  value: 'busy', child: Text('Занято')),
                              DropdownMenuItem(
                                  value: 'failed', child: Text('Ошибка')),
                            ],
                            onChanged: (value) =>
                                setSheet(() => status = value ?? 'all')),
                        const SizedBox(height: 18),
                        SizedBox(
                            width: double.infinity,
                            child: FilledButton(
                                onPressed: () => Navigator.pop(context, true),
                                child: const Text('Показать звонки')))
                      ])));
            }));
    if (apply == true) {
      setState(() {
        _from = from;
        _to = to;
        _status = status;
      });
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final period =
        '${DateFormat('dd.MM').format(_from)} — ${DateFormat('dd.MM').format(_to)}';
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 0,
        automaticallyImplyLeading: false,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(76),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(children: [
              const Expanded(
                  child: ChatSectionSwitcher(
                      callsSelected: true, padding: EdgeInsets.zero)),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: _searchVisible ? 'Закрыть поиск' : 'Поиск',
                icon: Icon(_searchVisible ? Icons.close : Icons.search),
                onPressed: () {
                  setState(() => _searchVisible = !_searchVisible);
                  if (!_searchVisible) {
                    _search.clear();
                    _debounce?.cancel();
                    FocusScope.of(context).unfocus();
                    _load();
                  }
                },
                style: IconButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.primary,
                  backgroundColor:
                      Theme.of(context).colorScheme.primary.withOpacity(0.10),
                  minimumSize: const Size(44, 44),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ]),
          ),
        ),
      ),
      bottomSheet: _playingCall == null
          ? null
          : Material(
              elevation: 18,
              child: SafeArea(
                  top: false,
                  child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
                      child: Row(children: [
                        Expanded(
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                              Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                      padding: const EdgeInsets.only(left: 14),
                                      child: Text(_playingCall?.party ?? '',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w800)))),
                              CallRecordingPlayer(url: _recordingUrl)
                            ])),
                        IconButton(
                            onPressed: () => setState(() {
                                  _recordingRequest++;
                                  _playingCall = null;
                                  _recordingUrl = null;
                                }),
                            icon: const Icon(Icons.close))
                      ])))),
      body: Column(children: [
        Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Column(children: [
              if (_searchVisible) ...[
                TextField(
                    controller: _search,
                    autofocus: true,
                    decoration: const InputDecoration(
                        hintText: 'Номер, клиент или сотрудник',
                        prefixIcon: Icon(Icons.search))),
                const SizedBox(height: 10),
              ],
              Row(children: [
                Expanded(
                    child: InkWell(
                        onTap: _filters,
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                            height: 48,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(
                                border: Border.all(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outlineVariant),
                                borderRadius: BorderRadius.circular(12)),
                            child: Text('Период: $period',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800))))),
                const SizedBox(width: 8),
                IconButton.outlined(
                    onPressed: _filters,
                    tooltip: 'Фильтры',
                    icon: const Icon(Icons.tune, size: 20))
              ]),
              const SizedBox(height: 10),
              Row(
                  children: [
                ('all', 'Все'),
                ('incoming', 'Входящие'),
                ('outgoing', 'Исходящие'),
                ('internal', 'Внутренние')
              ]
                      .map((item) => Expanded(
                          child: Padding(
                              padding: const EdgeInsets.only(right: 5),
                              child: item.$1 == _direction
                                  ? FilledButton(
                                      style: FilledButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 2),
                                          minimumSize: const Size(0, 44),
                                          textStyle:
                                              const TextStyle(fontSize: 10)),
                                      onPressed: () {},
                                      child: Text(item.$2, maxLines: 1))
                                  : OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 2),
                                          minimumSize: const Size(0, 44),
                                          textStyle:
                                              const TextStyle(fontSize: 10)),
                                      onPressed: () {
                                        setState(() => _direction = item.$1);
                                        _load();
                                      },
                                      child: Text(item.$2, maxLines: 1)))))
                      .toList())
            ])),
        Expanded(
            child: FutureBuilder<List<CallRecord>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return _CallsMessage(
                        icon: Icons.cloud_off_outlined,
                        title: 'Не удалось загрузить звонки',
                        action: _load);
                  }
                  final calls = snapshot.data ?? const [];
                  if (calls.isEmpty) {
                    return _CallsMessage(
                        icon: Icons.phone_in_talk_outlined,
                        title: 'За выбранный период звонков нет',
                        action: _load);
                  }
                  final groups = <DateTime, List<CallRecord>>{};
                  for (final call in calls) {
                    final local = bishkekTime(call.startedAt);
                    final day = DateTime(local.year, local.month, local.day);
                    groups.putIfAbsent(day, () => []).add(call);
                  }
                  return RefreshIndicator(
                      onRefresh: () async => _load(force: true),
                      child: ListView.builder(
                          padding: EdgeInsets.fromLTRB(
                              12, 4, 12, _playingCall == null ? 90 : 180),
                          itemCount: groups.length,
                          itemBuilder: (context, index) {
                            final day = groups.keys.elementAt(index);
                            return _CallDay(
                                day: day, calls: groups[day]!, onPlay: _play);
                          }));
                }))
      ]),
    );
  }
}

class _CallDay extends StatelessWidget {
  const _CallDay(
      {required this.day, required this.calls, required this.onPlay});
  final DateTime day;
  final List<CallRecord> calls;
  final ValueChanged<CallRecord> onPlay;

  @override
  Widget build(BuildContext context) {
    final now = bishkekNow();
    final today = DateTime(now.year, now.month, now.day);
    final label = day == today
        ? 'Сегодня, ${DateFormat('dd.MM').format(day)}'
        : day == today.subtract(const Duration(days: 1))
            ? 'Вчера, ${DateFormat('dd.MM').format(day)}'
            : DateFormat('dd.MM.yyyy').format(day);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
          child: Text(label,
              style: const TextStyle(
                  fontWeight: FontWeight.w800, color: Color(0xFF475467)))),
      Card(
          clipBehavior: Clip.antiAlias,
          margin: EdgeInsets.zero,
          child: Column(
              children: calls
                  .map((call) => _CallTile(call: call, onPlay: onPlay))
                  .toList())),
      const SizedBox(height: 6)
    ]);
  }
}

class _CallTile extends StatelessWidget {
  const _CallTile({required this.call, required this.onPlay});
  final CallRecord call;
  final ValueChanged<CallRecord> onPlay;

  @override
  Widget build(BuildContext context) {
    final isIncoming = call.direction == 'incoming';
    final isMissed = call.status != 'answered';
    final color = isMissed
        ? AppColors.danger
        : isIncoming
            ? const Color(0xFF079455)
            : Theme.of(context).colorScheme.primary;
    final title = call.contact?.displayName ?? call.party;
    return DecoratedBox(
        decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0xFFEAECF0)))),
        child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            leading: SizedBox(
                width: 66,
                child: Row(children: [
                  Text(DateFormat('HH:mm').format(bishkekTime(call.startedAt)),
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w800))
                ])),
            title: Row(children: [
              ClientAvatar(
                  displayName: title,
                  avatarUrl: call.contact?.avatarUrl ?? '',
                  radius: 14),
              const SizedBox(width: 7),
              Icon(
                  call.direction == 'outgoing'
                      ? Icons.call_made
                      : call.direction == 'internal'
                          ? Icons.swap_horiz
                          : Icons.call_received,
                  size: 15,
                  color: color),
              const SizedBox(width: 6),
              Expanded(
                  child: Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w800)))
            ]),
            trailing: call.recordingAvailable
                ? TextButton.icon(
                    onPressed: () => onPlay(call),
                    icon: const Icon(Icons.play_arrow, size: 18),
                    label: const Text('Слушать'))
                : const Text('—', style: TextStyle(color: Color(0xFF98A2B3))),
            children: [
              _Detail(label: 'Кто звонил', value: call.source),
              _Detail(label: 'Кому', value: call.destination),
              _Detail(
                  label: 'Тип звонка',
                  value: switch (call.direction) {
                    'incoming' => 'Входящий',
                    'outgoing' => 'Исходящий',
                    _ => 'Внутренний'
                  }),
              _Detail(
                  label: 'Дата и время',
                  value: DateFormat('dd.MM.yyyy HH:mm')
                      .format(bishkekTime(call.startedAt))),
              _Detail(
                  label: 'Результат',
                  value: switch (call.status) {
                    'answered' => 'Отвечен · ${_duration(call.billsec)}',
                    'busy' => 'Занято',
                    'failed' => 'Ошибка',
                    _ => 'Пропущен'
                  }),
              if (call.employee != null)
                Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(children: [
                      StaffAvatar(
                          name: call.employee!.fullName,
                          photo: call.employee!.photo,
                          radius: 16),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _Detail(
                              label: 'Сотрудник',
                              value: call.employee!.fullName)),
                    ]))
              else
                _Detail(
                    label: 'Сотрудник',
                    value: call.employeeExtension.isEmpty
                        ? 'Не назначен'
                        : 'Сотрудник ${call.employeeExtension}')
            ]));
  }

  static String _duration(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
            width: 105,
            child: Text(label,
                style: const TextStyle(
                    color: Color(0xFF667085),
                    fontSize: 12,
                    fontWeight: FontWeight.w700))),
        Expanded(
            child: Text(value.isEmpty ? '—' : value,
                textAlign: TextAlign.right,
                style:
                    const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)))
      ]));
}

class _CallsMessage extends StatelessWidget {
  const _CallsMessage(
      {required this.icon, required this.title, required this.action});
  final IconData icon;
  final String title;
  final VoidCallback action;
  @override
  Widget build(BuildContext context) => Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 46, color: const Color(0xFF98A2B3)),
        const SizedBox(height: 12),
        Text(title),
        const SizedBox(height: 8),
        TextButton(onPressed: action, child: const Text('Обновить'))
      ]));
}
