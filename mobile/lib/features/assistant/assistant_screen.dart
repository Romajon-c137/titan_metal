import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../app/router.dart';
import '../../core/data/backend_provider.dart';
import '../../core/data/http_backend.dart';
import '../../core/errors/problem.dart';
import '../../core/time/bishkek_time.dart';
import 'assistant_markdown.dart';

class AssistantScreen extends ConsumerStatefulWidget {
  const AssistantScreen({super.key});

  @override
  ConsumerState<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends ConsumerState<AssistantScreen> {
  final _focus = TextEditingController();
  final _iso = DateFormat('yyyy-MM-dd');
  final _display = DateFormat('dd.MM.yyyy');
  late DateTimeRange _period;
  Map<String, dynamic>? _report, _usage;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final today = DateUtils.dateOnly(bishkekNow());
    _period = DateTimeRange(
      start: DateTime(today.year, today.month, today.day - 29),
      end: today,
    );
    _load();
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _pickPeriod() async {
    final period = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateUtils.dateOnly(bishkekNow()),
      initialDateRange: _period,
    );
    if (period == null || !mounted) return;
    setState(() {
      _period = period;
      _report = null;
    });
    await _load();
  }

  Future<void> _load({bool analyze = false}) async {
    final backend = ref.read(backendProvider);
    if (backend is! HttpBackend) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report = await backend.assistantCompletedReport(
        _iso.format(_period.start),
        _iso.format(_period.end),
        focus: analyze ? _focus.text.trim() : null,
      );
      if (!mounted) return;
      setState(() => _report = report);
      final usage = report['usage'] as Map<String, dynamic>? ??
          await backend.assistantUsage();
      if (mounted) setState(() => _usage = usage);
    } on Problem catch (error) {
      if (mounted) setState(() => _error = error.userMessage);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _money(Object? value) => value == null
      ? 'Сумма не указана'
      : NumberFormat.decimalPattern('ru').format(value as num) + ' сом';

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final usage = _usage;
    final connected = usage?['enabled'] == true;
    final spent = (usage?['spent_usd'] as num?) ?? 0;
    final reserved = (usage?['reserved_usd'] as num?) ?? 0;
    final budget = (usage?['budget_usd'] as num?) ?? 20;
    final budgetReached = spent + reserved >= budget;
    final periodLabel =
        [_period.start, _period.end].map(_display.format).join(' — ');
    return Scaffold(
      appBar: AppBar(title: const Text('Отчёты ИИ-помощника')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Завершённые заказы',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _loading ? null : _pickPeriod,
                  icon: const Icon(Icons.date_range_outlined),
                  label: Text(periodLabel),
                ),
              ),
              if (_loading) const LinearProgressIndicator(),
              if (report != null) ...[
                const SizedBox(height: 12),
                Text(
                    '${report['count']} заказов · ${_money(report['total_amount'])}',
                    style: Theme.of(context).textTheme.titleLarge),
                if (report['missing_amount_count'] != 0)
                  Text('Без итоговой суммы: ${report['missing_amount_count']}'),
              ],
              if (usage != null) ...[
                const SizedBox(height: 16),
                if (connected) ...[
                  TextField(
                    controller: _focus,
                    enabled: !_loading && !budgetReached,
                    maxLength: 480,
                    decoration: const InputDecoration(
                      labelText: 'Что разобрать в отчёте?',
                      hintText: 'Например, на какие суммы обратить внимание',
                    ),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.icon(
                      onPressed: _loading || budgetReached || report == null
                          ? null
                          : () => _load(analyze: true),
                      icon: const Icon(Icons.auto_awesome_outlined),
                      label: const Text('Проанализировать'),
                    ),
                  ),
                ] else
                  const Text(
                      'ИИ пока не подключён. Итоги и отклонения доступны.'),
                const SizedBox(height: 8),
                Text(
                    'Расход за месяц: ${spent.toStringAsFixed(4)} USD из ${budget.toStringAsFixed(0)} USD'),
                Text('Запросов ИИ за месяц: ${usage['requests']}'),
                if (reserved > 0)
                  Text('Зарезервировано: ${reserved.toStringAsFixed(4)} USD'),
                if (budgetReached) const Text('Месячный лимит ИИ исчерпан'),
              ],
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
                if (report == null)
                  TextButton(
                      onPressed: _loading ? null : _load,
                      child: const Text('Повторить')),
              ],
              if (report?['analysis'] case final String analysis) ...[
                const SizedBox(height: 16),
                AssistantMarkdown(analysis),
              ],
              if (report != null && (report['flagged_count'] as num) > 0) ...[
                const SizedBox(height: 16),
                Text('На сверку · ${report['flagged_count']}',
                    style: Theme.of(context).textTheme.titleMedium),
                for (final item
                    in (report['flagged'] as List).cast<Map<String, dynamic>>())
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                        'Заказ №${item['number']} · ${_money(item['final_amount'])}'),
                    subtitle: Text((item['reasons'] as List).join(' · ')),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        context.push(AppRoutes.orderDetails(item['id'] as int)),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
