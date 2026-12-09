import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router.dart' show AppRoutes;
import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/errors/problem.dart';
import '../../core/time/bishkek_time.dart';
import '../../core/session/session_controller.dart';
import 'call_recording_player.dart';
import '../orders/create_order_screen.dart';

import '../../design_system/tokens.dart';
import '../../design_system/widgets/status_badge.dart';

enum _Section { own, missed, afterHours }

class _StaffCall {
  const _StaffCall(this.json);

  final Map<String, dynamic> json;

  String text(String key) => json[key] as String? ?? '';
  bool flag(String key) => json[key] == true;

  String get id => text('id');
  String get number => text('number');
  String get date => text('date');
  String get day => date.length >= 10 ? date.substring(0, 10) : date;
  String get time => date.length >= 16 ? date.substring(11, 16) : date;
  String get status => text('status');
  int get seconds => (json['seconds'] as num?)?.toInt() ?? 0;
  bool get incoming => text('direction') == 'Входящий';
  bool get answered => status == 'Отвечен';
  bool get resolved => status == 'Перезвонили';
  bool get awaitsCallback => !resolved && text('resolved_at').isEmpty;
  bool get hasAudio => flag('own') && flag('audio') && seconds > 0;
  bool get callable => RegExp(r'^\+?[0-9]{2,15}$').hasMatch(number);
  bool get hasClientPhone => RegExp(r'^\+?[0-9]{7,15}$').hasMatch(number);

  String get title => ['number_name', 'contact_name', 'number']
      .map(text)
      .firstWhere((value) => value.isNotEmpty, orElse: () => 'Номер скрыт');

  String get staffName {
    if (!answered && !resolved) return '';
    final namedStaff = text('staff_member_name').trim();
    final name = namedStaff.isNotEmpty
        ? namedStaff
        : answered
            ? text(incoming ? 'to_name' : 'from_name').trim()
            : '';
    return RegExp(r'^\d+$').hasMatch(name) ? '' : name;
  }

  String get participants {
    final from = text('from_name').isEmpty ? text('from') : text('from_name');
    final to = text('to_name').isEmpty ? text('to') : text('to_name');
    final staff = text('staff_member_name');
    return '${flag('internal') ? 'Внутренний · ' : ''}$from → $to'
        '${resolved && staff.isNotEmpty ? ' · $staff' : ''}';
  }

  String get duration =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  bool matches(String direction, String result, String query) {
    if ((direction == 'incoming' && !incoming) ||
        (direction == 'outgoing' && incoming)) {
      return false;
    }
    if (!(switch (result) {
      'answered' => answered,
      'missed' => !answered && !resolved,
      'resolved' => resolved,
      'audio' => hasAudio,
      _ => true,
    })) {
      return false;
    }
    final needle = query.trim().toLowerCase();
    return needle.isEmpty ||
        number.contains(needle.replaceAll(RegExp(r'[\s()-]'), '')) ||
        [
          'contact_name',
          'number_name',
          'from_name',
          'to_name',
          'staff_member_name'
        ].any((key) => text(key).toLowerCase().contains(needle));
  }
}

class StaffCallsScreen extends ConsumerStatefulWidget {
  const StaffCallsScreen({super.key, this.historyNumber});

  final String? historyNumber;

  @override
  ConsumerState<StaffCallsScreen> createState() => _StaffCallsScreenState();
}

class _StaffCallsScreenState extends ConsumerState<StaffCallsScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _pageSize = 30;
  static final _dateFormat = DateFormat('yyyy-MM-dd');
  static final _shortDate = DateFormat('dd.MM.yyyy');

  HttpBackend get _backend => ref.read(backendProvider) as HttpBackend;

  late DateTime _from;
  late DateTime _to;
  late DateTime _draftFrom;
  late DateTime _draftTo;
  Timer? _poll;
  bool _foreground = true;
  bool _loading = true;
  bool _filters = false;
  bool _allCalls = false;
  int _loadVersion = 0;
  int _page = 1;
  _Section _section = _Section.own;
  late final TabController _tabs;
  String _direction = 'all';
  String _result = 'all';
  String _query = '';
  String? _error;
  String? _audioId;
  String? _audioUrl;
  final _missingRecordings = <String>{};
  List<_StaffCall> _calls = const [];

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: _Section.values.length, vsync: this)
      ..addListener(_onSectionChanged);
    _to = _draftTo = DateUtils.dateOnly(bishkekNow());
    _from = _draftFrom = DateTime(_to.year, _to.month, _to.day - 6);
    WidgetsBinding.instance.addObserver(this);
    unawaited(_load());
    if (widget.historyNumber == null) {
      _poll = Timer.periodic(const Duration(seconds: 20), (_) {
        if (_foreground && !_loading) unawaited(_load(quiet: true));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground && !_loading && widget.historyNumber == null) {
      unawaited(_load(quiet: true));
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tabs.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _onSectionChanged() {
    final section = _Section.values[_tabs.index];
    if (section == _section) return;
    setState(() {
      _section = section;
      _page = 1;
      _audioId = _audioUrl = null;
    });
  }

  Future<void> _load({bool quiet = false}) async {
    final version = ++_loadVersion;
    if (!quiet) setState(() => _loading = true);
    try {
      final number = widget.historyNumber;
      final data = number == null
          ? await _backend.staffCalls(
              _dateFormat.format(_from), _dateFormat.format(_to))
          : await _backend.staffCallHistory(number);
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _calls = (data['calls'] as List)
            .cast<Map<String, dynamic>>()
            .map(_StaffCall.new)
            .toList();
        _allCalls = data['all_calls'] == true;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || version != _loadVersion) return;
      setState(() {
        _error = _message(error, 'Не удалось загрузить звонки.');
        _loading = false;
      });
    }
  }

  String _message(Object error, String fallback) =>
      error is Problem ? error.userMessage : fallback;

  void _notify(String message) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(message)));

  Future<void> _play(_StaffCall call) async {
    if (!_canPlay(call)) return;
    final close = _audioId == call.id;
    setState(() {
      _audioId = close ? null : call.id;
      _audioUrl = null;
    });
    if (close) return;
    try {
      final url = await _backend.staffRecordingUrl(call.id);
      if (mounted && _audioId == call.id) setState(() => _audioUrl = url);
    } catch (error) {
      if (!mounted || _audioId != call.id) return;
      setState(() {
        _audioId = null;
        if (error is Problem && error.status == 404) {
          _missingRecordings.add(call.id);
        }
      });
      _notify(_message(error, 'Не удалось открыть запись.'));
    }
  }

  bool _canPlay(_StaffCall call) =>
      call.hasAudio && !_missingRecordings.contains(call.id);

  Future<void> _dial(String number) async {
    try {
      final uri = Uri(scheme: 'sip', path: '$number@uy-bazar.akfaglass.kg');
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The browser may not have a SIP handler registered.
    }
    if (mounted) _notify('Не удалось открыть приложение для звонка.');
  }

  Future<void> _pickDate({required bool start}) async {
    final selected = await showDatePicker(
      context: context,
      initialDate: start ? _draftFrom : _draftTo,
      firstDate: DateTime(2000),
      lastDate: DateUtils.dateOnly(bishkekNow()),
    );
    if (selected == null || !mounted) return;
    setState(() {
      if (start) {
        _draftFrom = selected;
      } else {
        _draftTo = selected;
      }
    });
  }

  void _apply() {
    if (_draftTo.isBefore(_draftFrom) ||
        _draftTo.difference(_draftFrom).inDays > 31) {
      _notify('Выберите период не более 31 дня.');
      return;
    }
    setState(() {
      _from = _draftFrom;
      _to = _draftTo;
      _filters = false;
      _page = 1;
      _audioId = _audioUrl = null;
    });
    unawaited(_load());
  }

  Future<void> _callback(String id) async {
    final details = _backend.staffCallback(id);
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Обратный звонок'),
        content: FutureBuilder<Map<String, dynamic>>(
          future: details,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return const Text('Не удалось загрузить перезвон.');
            if (!snapshot.hasData) return const Text('Загружаем перезвон…');
            final call = _StaffCall(snapshot.data!);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(call.title,
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    '${call.participants} · ${call.day} ${call.time} · ${call.duration}'),
                if (_canPlay(call))
                  _CallbackAudio(backend: _backend, call: call),
              ],
            );
          },
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Закрыть')),
        ],
      ),
    );
  }

  void _createOrder(_StaffCall call) {
    setState(() => _audioId = _audioUrl = null);
    context.push(
      AppRoutes.createOrderFromCall,
      extra: CreateOrderArgs.fromPhone(call.number,
          clientName: call.text('contact_name')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final historyNumber = widget.historyNumber;
    if (historyNumber != null) return _history(historyNumber);
    final own = _calls.where((call) => call.flag('own')).toList();
    final missed = _calls.where((call) => call.flag('shared')).toList();
    final afterHours = _calls.where((call) => call.flag('afterhours')).toList();

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('Записи звонков'),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            onPressed: _loading ? null : () => _load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          tabs: [
            _sectionTab(_allCalls ? 'Все звонки' : 'Мои звонки', own.length),
            _sectionTab('Пропущенные',
                missed.where((call) => call.awaitsCallback).length),
            _sectionTab('Вне работы',
                afterHours.where((call) => call.awaitsCallback).length),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: TabBarView(
          controller: _tabs,
          children: [
            _sectionList(_Section.own, own),
            _sectionList(_Section.missed, missed),
            _sectionList(_Section.afterHours, afterHours),
          ],
        ),
      ),
    );
  }

  Tab _sectionTab(String label, int count) => Tab(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            if (count > 0) ...[
              const SizedBox(width: 6),
              Badge(label: Text(count > 99 ? '99+' : '$count')),
            ],
          ],
        ),
      );

  Widget _sectionList(_Section section, List<_StaffCall> calls) {
    final filtered = calls
        .where((call) => call.matches(_direction, _result, _query))
        .where((call) => _result != 'audio' || _canPlay(call))
        .toList();
    final active = section == _section;
    final pages = math.max(1, (filtered.length / _pageSize).ceil());
    final page = active ? math.min(_page, pages) : 1;
    final visible =
        filtered.skip((page - 1) * _pageSize).take(_pageSize).toList();
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: _load,
      child: SingleChildScrollView(
        key: PageStorageKey(section),
        physics: const AlwaysScrollableScrollPhysics(),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1440),
            child: Padding(
              padding: EdgeInsets.all(
                MediaQuery.sizeOf(context).width <= 700
                    ? AppSpacing.l
                    : AppSpacing.xl,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _filterPanel(),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(_error!,
                          style: TextStyle(color: theme.colorScheme.error)),
                    ),
                  const SizedBox(height: 8),
                  if (visible.isEmpty)
                    _empty()
                  else
                    for (var index = 0; index < visible.length; index++) ...[
                      if (index == 0 ||
                          visible[index - 1].day != visible[index].day)
                        _dayHeading(visible[index]),
                      _callCard(visible[index], showRecording: active),
                    ],
                  if (pages > 1)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton(
                          onPressed: page <= 1
                              ? null
                              : () => setState(() => _page = page - 1),
                          child: const Text('← Назад'),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Text('$page / $pages'),
                        ),
                        TextButton(
                          onPressed: page >= pages
                              ? null
                              : () => setState(() => _page = page + 1),
                          child: const Text('Далее →'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _history(String number) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Назад',
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(AppRoutes.calls);
            }
          },
        ),
        title: Text(number),
        actions: [
          IconButton(
            tooltip: 'Позвонить',
            icon: const Icon(Icons.call_outlined),
            onPressed: () => _dial(number),
          ),
          const SizedBox(width: AppSpacing.s),
        ],
      ),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: _load,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView.builder(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(AppSpacing.l),
                itemCount: _calls.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('История звонков',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: AppSpacing.s),
                        if (_error != null)
                          TextButton.icon(
                            icon: const Icon(Icons.refresh),
                            label: Text(_error!),
                            onPressed: _load,
                          )
                        else if (_calls.isEmpty)
                          _empty(),
                      ],
                    );
                  }
                  final call = _calls[index - 1];
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (index == 1 || _calls[index - 2].day != call.day)
                        _dayHeading(call),
                      _callCard(call, showNumber: false),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _panel({required Widget child}) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.m),
          child: child,
        ),
      );

  Widget _filterPanel() => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          OutlinedButton(
            onPressed: () => setState(() => _filters = !_filters),
            child: Row(children: [
              const Icon(Icons.tune, size: 18),
              const SizedBox(width: 8),
              const Expanded(child: Text('Фильтры')),
              Icon(_filters ? Icons.expand_less : Icons.expand_more, size: 18),
            ]),
          ),
          if (_filters)
            _panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final option in const {
                        'all': 'Все',
                        'incoming': '↙ Входящие',
                        'outgoing': '↗ Исходящие',
                      }.entries)
                        ChoiceChip(
                          label: Text(option.value),
                          selected: _direction == option.key,
                          onSelected: (_) => setState(() {
                            _direction = option.key;
                            _page = 1;
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: _result,
                    decoration: const InputDecoration(
                      labelText: 'Результат',
                    ),
                    items: [
                      for (final option in const {
                        'all': 'Все результаты',
                        'answered': 'С разговором',
                        'missed': 'Без ответа',
                        'resolved': 'Перезвонили',
                        'audio': 'С записью',
                      }.entries)
                        DropdownMenuItem(
                            value: option.key, child: Text(option.value)),
                    ],
                    onChanged: (value) => setState(() {
                      _result = value!;
                      _page = 1;
                    }),
                  ),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton(
                      onPressed: () => _pickDate(start: true),
                      child: Text('С даты\n${_shortDate.format(_draftFrom)}',
                          textAlign: TextAlign.center),
                    )),
                    const SizedBox(width: 8),
                    Expanded(
                        child: OutlinedButton(
                      onPressed: () => _pickDate(start: false),
                      child: Text('По дату\n${_shortDate.format(_draftTo)}',
                          textAlign: TextAlign.center),
                    )),
                  ]),
                  const SizedBox(height: 8),
                  TextFormField(
                    initialValue: _query,
                    decoration: const InputDecoration(
                      labelText: 'Номер собеседника',
                      hintText: 'Имя или номер',
                      prefixIcon: Icon(Icons.search),
                    ),
                    onChanged: (value) => setState(() {
                      _query = value;
                      _page = 1;
                    }),
                    onFieldSubmitted: (_) => _apply(),
                  ),
                  const SizedBox(height: 8),
                  FilledButton(
                      onPressed: _apply, child: const Text('Показать')),
                ],
              ),
            ),
        ],
      );

  Widget _empty() => _panel(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 18),
          child: Column(
            children: [
              Icon(Icons.phone_outlined,
                  color: Theme.of(context).colorScheme.onSurfaceVariant),
              const SizedBox(height: 8),
              Text(_loading ? 'Загружаем звонки…' : 'Звонков не найдено',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      );

  Widget _dayHeading(_StaffCall call) {
    final date = DateTime.tryParse(call.day);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 7, 2, 8),
      child: Text(
          date == null
              ? call.day
              : MaterialLocalizations.of(context).formatFullDate(date),
          style: Theme.of(context).textTheme.labelLarge),
    );
  }

  Widget _callAction(IconData icon, String tooltip, VoidCallback onPressed) =>
      IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon),
        iconSize: 20,
        color: Theme.of(context).colorScheme.primary,
        visualDensity: VisualDensity.compact,
      );

  Widget _callCard(_StaffCall call,
      {bool showNumber = true, bool showRecording = true}) {
    final canPlay = _canPlay(call);
    final audioOpen = showRecording && canPlay && _audioId == call.id;
    final callbackId = call.text('callback_id');
    final theme = Theme.of(context);
    final text = theme.textTheme;
    final secondary = theme.colorScheme.onSurfaceVariant;
    final badge = StatusBadge(
      label: call.status,
      tone: call.answered || call.resolved
          ? BadgeTone.success
          : call.flag('shared') || call.flag('afterhours')
              ? BadgeTone.danger
              : BadgeTone.neutral,
      dense: true,
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _panel(
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        call.seconds > 0
                            ? '${call.time} · ${call.duration}'
                            : call.time,
                        style: text.bodySmall?.copyWith(color: secondary),
                      ),
                      if (showNumber) ...[
                        const SizedBox(height: AppSpacing.xs),
                        if (call.callable)
                          InkWell(
                            onTap: () {
                              setState(() => _audioId = _audioUrl = null);
                              context.push(AppRoutes.callHistory(call.number));
                            },
                            child: Text(call.number,
                                style: text.titleMedium?.copyWith(
                                    color: theme.colorScheme.primary)),
                          )
                        else
                          Text(
                              call.number.isEmpty ? 'Номер скрыт' : call.number,
                              style: text.titleMedium),
                      ],
                      if (call.staffName.isNotEmpty)
                        Text(call.staffName, style: text.bodySmall),
                      const SizedBox(height: AppSpacing.xs),
                      Wrap(
                        spacing: AppSpacing.xs,
                        runSpacing: AppSpacing.xs,
                        children: [
                          StatusBadge(
                            label: call.incoming ? 'Входящий' : 'Исходящий',
                            tone: BadgeTone.primary,
                            dense: true,
                          ),
                          if (callbackId.isEmpty)
                            badge
                          else
                            InkWell(
                              onTap: () => _callback(callbackId),
                              borderRadius:
                                  BorderRadius.circular(AppRadii.small),
                              child: badge,
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showNumber && call.callable)
                      _callAction(Icons.call_outlined, 'Позвонить',
                          () => _dial(call.number)),
                    if (canPlay)
                      _callAction(
                        audioOpen
                            ? Icons.stop_circle_outlined
                            : Icons.play_circle_outline,
                        audioOpen ? 'Закрыть запись' : 'Слушать запись',
                        () => _play(call),
                      ),
                    if (showNumber &&
                        call.hasClientPhone &&
                        ref.watch(sessionControllerProvider).isAdmin)
                      _callAction(
                          Icons.add, 'Создать заказ', () => _createOrder(call)),
                  ],
                ),
              ],
            ),
            if (audioOpen)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: CallRecordingPlayer(
                  url: _audioUrl,
                  durationMs: call.seconds * 1000,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CallbackAudio extends StatefulWidget {
  const _CallbackAudio({required this.backend, required this.call});

  final HttpBackend backend;
  final _StaffCall call;

  @override
  State<_CallbackAudio> createState() => _CallbackAudioState();
}

class _CallbackAudioState extends State<_CallbackAudio> {
  late final _url = widget.backend.staffRecordingUrl(widget.call.id);

  @override
  Widget build(BuildContext context) => FutureBuilder<String>(
        future: _url,
        builder: (context, snapshot) {
          if (snapshot.error case Problem(status: 404)) {
            return const SizedBox.shrink();
          }
          if (snapshot.hasError)
            return const Text('Не удалось открыть запись.');
          return CallRecordingPlayer(
            url: snapshot.data,
            durationMs: widget.call.seconds * 1000,
          );
        },
      );
}
