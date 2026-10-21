import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../../app/router.dart';
import '../../core/data/backend_provider.dart';
import '../../core/errors/problem.dart';
import '../../core/models/models.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/widgets/loader.dart';
import '../../design_system/widgets/master_group_badge.dart';
import '../../design_system/widgets/phone_field.dart';
import '../../design_system/widgets/status_badge.dart';

String _errorText(Object error) {
  if (error is Problem) {
    final fields =
        error.errors?.values.expand((v) => v).map((e) => e.message).join('\n');
    return fields?.isNotEmpty == true ? fields! : error.userMessage;
  }
  return 'Не удалось выполнить действие. Проверьте соединение и повторите.';
}

Widget _card(BuildContext context,
        {required String title,
        required IconData icon,
        required Widget child}) =>
    Card(
      margin: const EdgeInsets.only(bottom: 16),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side:
              BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
      child: Padding(
          padding: const EdgeInsets.all(18),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon,
                  color: Theme.of(context).colorScheme.primary, size: 22),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleMedium))
            ]),
            const SizedBox(height: 16),
            child,
          ])),
    );

class AdministrationScreen extends ConsumerStatefulWidget {
  const AdministrationScreen({super.key});
  @override
  ConsumerState<AdministrationScreen> createState() =>
      _AdministrationScreenState();
}

class _AdministrationScreenState extends ConsumerState<AdministrationScreen> {
  late Future<Map<String, dynamic>> _future;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _future = ref.read(backendProvider).administrationRead('overview');
  }

  Future<void> _open(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<bool>(builder: (_) => page));
    if (mounted) setState(_refresh);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Администрирование'), actions: [
          IconButton(
              tooltip: 'Обновить',
              onPressed: () => setState(_refresh),
              icon: const Icon(Icons.refresh))
        ]),
        body: FutureBuilder<Map<String, dynamic>>(
            future: _future,
            builder: (_, snap) {
              if (snap.connectionState != ConnectionState.done)
                return const AppLoader();
              if (snap.hasError)
                return AppErrorView(
                    message: _errorText(snap.error!),
                    onRetry: () => setState(_refresh));
              final data = snap.data!;
              Widget link(String title, String subtitle, IconData icon,
                      VoidCallback tap) =>
                  Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18, vertical: 8),
                          leading: Icon(icon,
                              color: Theme.of(context).colorScheme.primary),
                          title: Text(title,
                              style: Theme.of(context).textTheme.titleMedium),
                          subtitle: Text(subtitle),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: tap));
              return SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Center(
                      child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _card(context,
                                    title: data['company']['name'] as String,
                                    icon: Icons.business_outlined,
                                    child: Text(
                                        'Управление компанией, командой и рабочими справочниками',
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium)),
                                link(
                                    'Компания',
                                    'Название, контакты, адрес и часовой пояс',
                                    Icons.business_outlined,
                                    () => _open(AdminFormScreen.company(
                                        data['company']
                                            as Map<String, dynamic>))),
                                link(
                                    'Сотрудники и доступы',
                                    '${data['active_staff_count']} активных · ${data['staff_count']} всего',
                                    Icons.manage_accounts_outlined,
                                    () => _open(
                                        const AdminListScreen(kind: 'team'))),
                                link(
                                    'Районы',
                                    '${data['district_count']} активных · порядок отображения',
                                    Icons.map_outlined,
                                    () => _open(const AdminListScreen(
                                        kind: 'districts'))),
                                link(
                                    'Контакты',
                                    '${data['contact_count']} клиентов · имена и заметки',
                                    Icons.contacts_outlined,
                                    () => context.go('/more/contacts')),
                                link(
                                    'Запросы сотрудников',
                                    '${data['pending_requests']} ожидают решения',
                                    Icons.mark_email_unread_outlined,
                                    () => context.go(AppRoutes.requests)),
                                link(
                                    'Заказы',
                                    'Редактирование, назначение и подтверждение',
                                    Icons.receipt_long_outlined,
                                    () => context.go(AppRoutes.orders)),
                                link(
                                    'WhatsApp',
                                    'Состояние подключения',
                                    Icons.chat_outlined,
                                    () =>
                                        _open(const AdminConnectionsScreen())),
                                link(
                                    'Журнал изменений',
                                    'Кто изменял настройки и доступы',
                                    Icons.history_outlined,
                                    () => _open(
                                        const AdminListScreen(kind: 'audit'))),
                              ]))));
            }),
      );
}

class AdminListScreen extends ConsumerStatefulWidget {
  const AdminListScreen({super.key, required this.kind});
  final String kind;
  @override
  ConsumerState<AdminListScreen> createState() => _AdminListScreenState();
}

class _AdminListScreenState extends ConsumerState<AdminListScreen> {
  late Future<Map<String, dynamic>> _future;
  String _query = '';
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    _future = ref.read(backendProvider).administrationRead(widget.kind);
  }

  Future<void> _edit(Map<String, dynamic>? item) async {
    final page = widget.kind == 'team'
        ? AdminFormScreen.staff(item)
        : AdminFormScreen.district(item);
    await Navigator.of(context)
        .push(MaterialPageRoute<bool>(builder: (_) => page));
    if (mounted) setState(_refresh);
  }

  @override
  Widget build(BuildContext context) {
    final audit = widget.kind == 'audit';
    final team = widget.kind == 'team';
    return Scaffold(
      appBar: AppBar(
          title: Text(audit
              ? 'Журнал изменений'
              : team
                  ? 'Сотрудники и доступы'
                  : 'Районы'),
          actions: [
            IconButton(
                tooltip: 'Обновить',
                onPressed: () => setState(_refresh),
                icon: const Icon(Icons.refresh))
          ]),
      floatingActionButton: audit
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _edit(null),
              icon: const Icon(Icons.add),
              label: Text(team ? 'Добавить сотрудника' : 'Добавить район')),
      body: Center(
          child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(children: [
                Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                    child: TextField(
                        decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText:
                                team ? 'Имя или номер телефона' : 'Поиск'),
                        onChanged: (value) =>
                            setState(() => _query = value.toLowerCase()))),
                Expanded(
                    child: FutureBuilder<Map<String, dynamic>>(
                        future: _future,
                        builder: (_, snap) {
                          if (snap.connectionState != ConnectionState.done)
                            return const AppLoader();
                          if (snap.hasError)
                            return AppErrorView(
                                message: _errorText(snap.error!),
                                onRetry: () => setState(_refresh));
                          final items = (snap.data!['results'] as List)
                              .cast<Map<String, dynamic>>()
                              .where((item) => [
                                    item['full_name'],
                                    item['phone'],
                                    item['name'],
                                    item['actor'],
                                    _auditLabel(item['action'])
                                  ].join(' ').toLowerCase().contains(_query))
                              .toList();
                          if (items.isEmpty)
                            return const Center(
                                child: Text('Ничего не найдено'));
                          return ListView.builder(
                              padding:
                                  const EdgeInsets.fromLTRB(20, 0, 20, 100),
                              itemCount: items.length,
                              itemBuilder: (_, i) {
                                final item = items[i];
                                if (audit)
                                  return Card(
                                      child: ListTile(
                                          leading: const Icon(Icons.history),
                                          title:
                                              Text(_auditLabel(item['action'])),
                                          subtitle: Text(
                                              '${item['actor']} · ${DateFormat('dd.MM.yyyy HH:mm').format(DateTime.parse(item['created_at'] as String).toLocal())}')));
                                final name =
                                    (item[team ? 'full_name' : 'name'] ?? '')
                                        as String;
                                final masterGroup = MasterGroupX.parse(
                                    item['work_group'] as String?);
                                return Card(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    child: ListTile(
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                                horizontal: 16, vertical: 8),
                                        leading: CircleAvatar(
                                            child: Icon(team
                                                ? Icons.person_outline
                                                : Icons.place_outlined)),
                                        title: Text(name,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleMedium),
                                        subtitle: team
                                            ? Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text('${item['phone']}'),
                                                  const SizedBox(height: 6),
                                                  if (item['role'] == 'admin')
                                                    const StatusBadge(
                                                        label: 'Администратор',
                                                        tone: BadgeTone.primary,
                                                        dense: true)
                                                  else
                                                    MasterGroupBadge(
                                                        group: masterGroup,
                                                        dense: true),
                                                ],
                                              )
                                            : Text(
                                                '${item['is_active'] == true ? 'Активен' : 'Скрыт'} · порядок ${item['sort_order']}'),
                                        isThreeLine: team,
                                        trailing:
                                            const Icon(Icons.chevron_right),
                                        onTap: () => _edit(item)));
                              });
                        })),
              ]))),
    );
  }
}

String _auditLabel(dynamic action) =>
    const {
      'company.updated': 'Изменены данные компании',
      'staff.created': 'Добавлен сотрудник',
      'staff.updated': 'Изменены данные сотрудника',
      'staff.sessions_revoked': 'Завершены сессии сотрудника',
      'district.created': 'Добавлен район',
      'district.updated': 'Изменён район'
    }[action] ??
    (action?.toString() ?? '');

class AdminFormScreen extends ConsumerStatefulWidget {
  const AdminFormScreen._({required this.kind, this.item});
  factory AdminFormScreen.company(Map<String, dynamic> item) =>
      AdminFormScreen._(kind: 'company', item: item);
  factory AdminFormScreen.staff(Map<String, dynamic>? item) =>
      AdminFormScreen._(kind: 'team', item: item);
  factory AdminFormScreen.district(Map<String, dynamic>? item) =>
      AdminFormScreen._(kind: 'districts', item: item);
  final String kind;
  final Map<String, dynamic>? item;
  @override
  ConsumerState<AdminFormScreen> createState() => _AdminFormScreenState();
}

class _AdminFormScreenState extends ConsumerState<AdminFormScreen> {
  final _form = GlobalKey<FormState>();
  final Map<String, TextEditingController> _fields = {};
  bool _busy = false, _showPassword = false, _active = true;
  String _role = 'employee', _workGroup = 'primary', _timezone = 'Asia/Bishkek';
  String? _error;
  String? _photo;
  Uint8List? _photoBytes;
  TextEditingController field(String key) => _fields.putIfAbsent(key,
      () => TextEditingController(text: widget.item?[key]?.toString() ?? ''));
  @override
  void initState() {
    super.initState();
    _photo = widget.item?['photo'] as String?;
    if (_photo?.isNotEmpty == true) {
      try {
        _photoBytes = base64Decode(_photo!.split(',').last);
      } on FormatException {
        _photoBytes = null;
      }
    }
    _active = widget.item?['is_active'] as bool? ?? true;
    _role = widget.item?['role'] as String? ?? 'employee';
    _workGroup = widget.item?['work_group'] as String? ?? 'primary';
    _timezone = widget.item?['timezone'] as String? ?? 'Asia/Bishkek';
  }

  @override
  void dispose() {
    for (final value in _fields.values) {
      value.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhoto() async {
    try {
      final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 512,
          maxHeight: 512,
          imageQuality: 80);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 512 * 1024) {
        setState(() => _error = 'Выберите фото до 512 КБ');
        return;
      }
      final mime = bytes.length >= 3 && bytes[0] == 0xff && bytes[1] == 0xd8
          ? 'image/jpeg'
          : bytes.length >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50
              ? 'image/png'
              : bytes.length >= 12 &&
                      ascii.decode(bytes.sublist(0, 4), allowInvalid: true) ==
                          'RIFF' &&
                      ascii.decode(bytes.sublist(8, 12), allowInvalid: true) ==
                          'WEBP'
                  ? 'image/webp'
                  : null;
      if (mime == null) {
        setState(() => _error = 'Выберите фото JPEG, PNG или WebP');
        return;
      }
      setState(() {
        _photoBytes = bytes;
        _photo = 'data:$mime;base64,${base64Encode(bytes)}';
        _error = null;
      });
    } on PlatformException {
      if (mounted) setState(() => _error = 'Не удалось открыть фото');
    }
  }

  Widget _numberInput(String key, String label, int min, int max) => Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: TextFormField(
        controller: field(key),
        enabled: !_busy,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3)
        ],
        decoration: InputDecoration(labelText: label),
        validator: (value) {
          if (value == null || value.isEmpty) return null;
          final number = int.tryParse(value);
          return number == null || number < min || number > max
              ? 'Укажите число от $min до $max'
              : null;
        },
      ));

  Widget input(String key, String label,
          {bool required = false,
          int maxLength = 120,
          int lines = 1,
          TextInputType? keyboard}) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TextFormField(
              controller: field(key),
              enabled: !_busy,
              maxLength: maxLength,
              minLines: lines,
              maxLines: lines == 1 ? 1 : lines + 2,
              keyboardType: keyboard,
              decoration: InputDecoration(labelText: label, counterText: ''),
              validator: (value) => required && (value ?? '').trim().length < 2
                  ? 'Заполните поле'
                  : null));
  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final creating = widget.item == null;
    try {
      final values = <String, dynamic>{
        for (final entry in _fields.entries) entry.key: entry.value.text.trim()
      };
      if (widget.kind == 'team') {
        for (final key in ['age', 'experience_years']) {
          values[key] = int.tryParse(field(key).text);
        }
        if (_photo != null) values['photo'] = _photo;
        values['role'] = _role;
        if (_role == 'employee') values['work_group'] = _workGroup;
        values['is_active'] = _active;
        values['password'] = field('password').text;
        if (values['password'] == '') values.remove('password');
      } else if (widget.kind == 'districts') {
        values['is_active'] = _active;
        values['sort_order'] = int.tryParse(field('sort_order').text) ?? 0;
      } else {
        values['timezone'] = _timezone;
      }
      final path = widget.kind == 'company'
          ? 'company'
          : creating
              ? widget.kind
              : '${widget.kind}/${widget.item!['id']}';
      final result = await ref
          .read(backendProvider)
          .administrationWrite(path, values, create: creating);
      if (!mounted) return;
      final me = ref.read(sessionControllerProvider).me;
      final selfChanged = widget.kind == 'team' && result['id'] == me?.id;
      if (selfChanged &&
          (values.containsKey('password') || values['phone'] != me?.phone)) {
        ref.read(sessionControllerProvider.notifier).signOut();
        context.go(AppRoutes.login);
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, true);
      messenger.showSnackBar(const SnackBar(content: Text('Сохранено')));
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _revoke() async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                title: const Text('Завершить все сессии?'),
                content: const Text(
                    'Пользователю потребуется снова войти по номеру и паролю.'),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Отмена')),
                  FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Завершить'))
                ]));
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(backendProvider).administrationWrite(
          'team/${widget.item!['id']}/revoke', {},
          create: true);
      if (!mounted) return;
      if (widget.item!['id'] == ref.read(sessionControllerProvider).me?.id) {
        ref.read(sessionControllerProvider.notifier).signOut();
        context.go(AppRoutes.login);
        return;
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Все сессии завершены')));
    } catch (error) {
      if (mounted) setState(() => _error = _errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = widget.kind == 'team',
        company = widget.kind == 'company',
        creating = widget.item == null;
    final self = staff &&
        widget.item?['id'] == ref.watch(sessionControllerProvider).me?.id;
    return Scaffold(
      appBar: AppBar(
          title: Text(company
              ? 'Компания'
              : staff
                  ? (creating ? 'Добавить сотрудника' : 'Сотрудник')
                  : (creating ? 'Добавить район' : 'Район'))),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: FilledButton.icon(
                          onPressed: _busy ? null : _save,
                          icon: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.check),
                          label: Text(_busy ? 'Сохранение…' : 'Сохранить')))))),
      body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Form(
                      key: _form,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (company) ...[
                              _card(context,
                                  title: 'Данные компании',
                                  icon: Icons.business_outlined,
                                  child: Column(children: [
                                    input('name', 'Название компании',
                                        required: true),
                                    PhoneField(
                                        controller: field('phone'),
                                        label: 'Телефон компании',
                                        required: false),
                                    const SizedBox(height: 16),
                                    input('email', 'Электронная почта',
                                        maxLength: 254,
                                        keyboard: TextInputType.emailAddress),
                                    input('address', 'Адрес',
                                        maxLength: 300, lines: 2),
                                    input('description', 'О компании',
                                        maxLength: 2000, lines: 3)
                                  ])),
                              _card(context,
                                  title: 'Настройки',
                                  icon: Icons.settings_outlined,
                                  child: DropdownButtonFormField<String>(
                                      value: _timezone,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                          labelText: 'Часовой пояс'),
                                      items: {
                                        _timezone,
                                        'Asia/Bishkek',
                                        'Asia/Almaty',
                                        'Asia/Tashkent',
                                        'Europe/Moscow',
                                        'UTC'
                                      }
                                          .map((v) => DropdownMenuItem(
                                              value: v, child: Text(v)))
                                          .toList(),
                                      onChanged: _busy
                                          ? null
                                          : (v) =>
                                              setState(() => _timezone = v!))),
                            ] else if (staff) ...[
                              _card(context,
                                  title: 'Личные данные',
                                  icon: Icons.person_outline,
                                  child: Column(children: [
                                    input('full_name', 'Имя и фамилия',
                                        required: true),
                                    PhoneField(controller: field('phone')),
                                    const SizedBox(height: 16),
                                    _numberInput(
                                        'age', 'Возраст (лет)', 1, 120),
                                    _numberInput('experience_years',
                                        'Стаж (лет)', 0, 100),
                                    Row(children: [
                                      CircleAvatar(
                                        radius: 30,
                                        backgroundImage: _photoBytes == null
                                            ? null
                                            : MemoryImage(_photoBytes!),
                                        child: _photoBytes == null
                                            ? const Icon(Icons.person_outline)
                                            : null,
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                          child: OutlinedButton.icon(
                                        onPressed: _busy ? null : _pickPhoto,
                                        icon: const Icon(
                                            Icons.add_a_photo_outlined),
                                        label: Text(_photoBytes == null
                                            ? 'Добавить фото'
                                            : 'Изменить фото'),
                                      )),
                                      if (_photoBytes != null)
                                        IconButton(
                                          tooltip: 'Удалить фото',
                                          onPressed: _busy
                                              ? null
                                              : () => setState(() {
                                                    _photoBytes = null;
                                                    _photo = '';
                                                  }),
                                          icon: const Icon(Icons.close),
                                        ),
                                    ]),
                                    const SizedBox(height: 16),
                                    input('pbx_extension',
                                        'Внутренний номер FreePBX',
                                        maxLength: 8,
                                        keyboard: TextInputType.number),
                                  ])),
                              _card(context,
                                  title: 'Доступ к компании',
                                  icon: Icons.admin_panel_settings_outlined,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        DropdownButtonFormField<String>(
                                            value: _role,
                                            isExpanded: true,
                                            decoration: const InputDecoration(
                                                labelText: 'Роль'),
                                            items: const [
                                              DropdownMenuItem(
                                                  value: 'employee',
                                                  child: Text('Сотрудник')),
                                              DropdownMenuItem(
                                                  value: 'admin',
                                                  child: Text('Администратор'))
                                            ],
                                            onChanged: _busy || self
                                                ? null
                                                : (v) =>
                                                    setState(() => _role = v!)),
                                        const SizedBox(height: 12),
                                        if (_role == 'employee') ...[
                                          DropdownButtonFormField<String>(
                                              value: _workGroup,
                                              isExpanded: true,
                                              decoration: const InputDecoration(
                                                  labelText:
                                                      'Группа мастеров *'),
                                              items: const [
                                                DropdownMenuItem(
                                                    value: 'primary',
                                                    child: Text(
                                                        'Основные мастера')),
                                                DropdownMenuItem(
                                                    value: 'street',
                                                    child:
                                                        Text('Уличный мастер')),
                                                DropdownMenuItem(
                                                    value: 'workshop',
                                                    child:
                                                        Text('Мастера Цеха')),
                                              ],
                                              onChanged: _busy
                                                  ? null
                                                  : (value) => setState(() =>
                                                      _workGroup = value!)),
                                          const SizedBox(height: 12),
                                        ],
                                        SwitchListTile.adaptive(
                                            contentPadding: EdgeInsets.zero,
                                            title: const Text('Доступ открыт'),
                                            subtitle: const Text(
                                                'Отключение блокирует вход и завершает сессии'),
                                            value: _active,
                                            onChanged: _busy || self
                                                ? null
                                                : (v) => setState(
                                                    () => _active = v)),
                                        const SizedBox(height: 12),
                                        Text(
                                            _role == 'employee'
                                                ? 'Сотрудник принимает свободный заказ и видит чат только своего активного заказа. Остальные действия — через запрос.'
                                                : 'Администратор управляет всей компанией, заказами, контактами и доступами.',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall),
                                      ])),
                              _card(context,
                                  title: creating
                                      ? 'Пароль для первого входа'
                                      : 'Смена пароля',
                                  icon: Icons.lock_outline,
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        TextFormField(
                                            controller: field('password'),
                                            enabled: !_busy,
                                            obscureText: !_showPassword,
                                            autofillHints: const [
                                              AutofillHints.newPassword
                                            ],
                                            decoration: InputDecoration(
                                                labelText: creating
                                                    ? 'Пароль'
                                                    : 'Новый пароль',
                                                helperText: creating
                                                    ? 'Минимум 8 символов'
                                                    : 'Оставьте пустым, чтобы сохранить текущий пароль',
                                                suffixIcon: IconButton(
                                                    tooltip: _showPassword
                                                        ? 'Скрыть пароль'
                                                        : 'Показать пароль',
                                                    onPressed: () => setState(
                                                        () => _showPassword =
                                                            !_showPassword),
                                                    icon: Icon(_showPassword
                                                        ? Icons
                                                            .visibility_off_outlined
                                                        : Icons
                                                            .visibility_outlined))),
                                            validator: (v) => (creating ||
                                                        (v ?? '').isNotEmpty) &&
                                                    (v ?? '').length < 8
                                                ? 'Минимум 8 символов'
                                                : null),
                                        if (!creating) ...[
                                          const SizedBox(height: 16),
                                          OutlinedButton.icon(
                                              onPressed: _busy ? null : _revoke,
                                              icon: const Icon(Icons.logout),
                                              label: const Text(
                                                  'Завершить все сессии'))
                                        ],
                                      ])),
                            ] else ...[
                              _card(context,
                                  title: 'Данные района',
                                  icon: Icons.map_outlined,
                                  child: Column(children: [
                                    input('name', 'Название района',
                                        required: true, maxLength: 80),
                                    input('sort_order', 'Порядок отображения',
                                        keyboard: TextInputType.number),
                                    SwitchListTile.adaptive(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text(
                                            'Доступен для новых заказов'),
                                        subtitle: const Text(
                                            'История существующих заказов сохраняется'),
                                        value: _active,
                                        onChanged: _busy
                                            ? null
                                            : (v) =>
                                                setState(() => _active = v))
                                  ])),
                            ],
                            if (_error != null)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 16),
                                  child: Text(_error!,
                                      style: TextStyle(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .error))),
                          ]))))),
    );
  }
}

class AdminConnectionsScreen extends ConsumerStatefulWidget {
  const AdminConnectionsScreen({super.key});
  @override
  ConsumerState<AdminConnectionsScreen> createState() =>
      _AdminConnectionsScreenState();
}

class _AdminConnectionsScreenState
    extends ConsumerState<AdminConnectionsScreen> {
  late Future<Map<String, dynamic>> _future;
  @override
  void initState() {
    super.initState();
    _future = ref.read(backendProvider).administrationRead('overview');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('WhatsApp'), actions: [
        IconButton(
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _future =
                ref.read(backendProvider).administrationRead('overview')))
      ]),
      body: FutureBuilder<Map<String, dynamic>>(
          future: _future,
          builder: (_, snap) {
            if (snap.connectionState != ConnectionState.done)
              return const AppLoader();
            if (snap.hasError)
              return AppErrorView(message: _errorText(snap.error!));
            final items = (snap.data!['integrations'] as List)
                .cast<Map<String, dynamic>>();
            return ListView(padding: const EdgeInsets.all(20), children: [
              for (final item in items)
                _card(context,
                    title: 'WhatsApp · ${item['name']}',
                    icon: Icons.chat_outlined,
                    child: Text(item['state'] == 'authorized'
                        ? 'Подключён'
                        : item['state'] == 'notAuthorized'
                            ? 'Требуется повторное подключение'
                            : 'Состояние: ${item['state']}')),
              if (items.isEmpty) const Text('Подключённых аккаунтов нет')
            ]);
          }));
}
