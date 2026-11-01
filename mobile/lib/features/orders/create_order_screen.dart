import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import '../../app/router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors/problem.dart';
import '../contacts/contact_picker.dart';
import '../contacts/contact_create_screen.dart';
import '../../core/data/backend_provider.dart';
import '../../core/models/models.dart';
import '../../design_system/widgets/money_field.dart';

final orderPhotoPickerProvider = Provider<ImagePicker>((ref) => ImagePicker());

class CreateOrderArgs {
  const CreateOrderArgs({required this.contact, required this.conversationId});
  final Contact contact;
  final int conversationId;
}

class CreateOrderScreen extends ConsumerStatefulWidget {
  const CreateOrderScreen({super.key, this.args, this.order});
  final CreateOrderArgs? args;
  final Order? order;

  @override
  ConsumerState<CreateOrderScreen> createState() => _CreateOrderScreenState();
}

class _CreateOrderScreenState extends ConsumerState<CreateOrderScreen> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _address = TextEditingController();
  final _total = TextEditingController();
  final _advance = TextEditingController();
  final _employee = TextEditingController();
  int? _districtId;
  MasterGroup? _workGroup;
  Contact? _selectedContact;
  bool _busy = false;
  final List<XFile> _photos = [];
  int? _createdOrderId;
  String? _error;
  ChatMessage? _chatLocation;
  String? _suggestedAddress;
  late Future<List<District>> _districts;
  late Future<List<Contact>> _contacts;

  @override
  void initState() {
    super.initState();
    _selectedContact = widget.args?.contact;
    final order = widget.order;
    if (order != null) {
      _title.text = order.title;
      _description.text = order.description ?? '';
      _address.text = order.address ?? '';
      _districtId = order.district.id;
      _workGroup = order.workGroup;
      _total.text = (order.totalAmount ?? 0).toString();
      _advance.text = (order.advanceAmount ?? 0).toString();
      _employee.text = (order.employeeAmount ?? 0).toString();
    }
    final backend = ref.read(backendProvider);
    _districts = backend.districts();
    _contacts = backend.contacts();
    _prefillLocation();
  }

  Future<Contact?> _createContact(String query) async {
    final isPhone = RegExp(r'^[+\d\s().-]+$').hasMatch(query) &&
        query.replaceAll(RegExp(r'\D'), '').isNotEmpty;
    return Navigator.of(context).push<Contact>(MaterialPageRoute(
        builder: (_) => ContactCreateScreen(
            returnContact: true,
            initialPhone: isPhone ? query : '',
            initialName: isPhone ? '' : query)));
  }

  Future<void> _prefillLocation() async {
    final args = widget.args;
    if (args == null || widget.order != null) return;
    try {
      final location = await ref
          .read(backendProvider)
          .latestChatLocation(args.conversationId);
      if (!mounted ||
          _selectedContact?.id != args.contact.id ||
          location == null ||
          location.direction != 'in' ||
          !location.isLocation) return;
      final name = location.locationName?.trim() ?? '';
      final address = location.locationAddress?.trim() ?? '';
      final coordinates =
          '${location.latitude!.toStringAsFixed(6)}, ${location.longitude!.toStringAsFixed(6)}';
      setState(() {
        _chatLocation = location;
        _suggestedAddress = address.isNotEmpty
            ? address
            : name.isEmpty
                ? coordinates
                : '$name · $coordinates';
        if (_address.text.trim().isEmpty) _address.text = _suggestedAddress!;
      });
    } catch (_) {
      if (mounted)
        setState(() => _error =
            'Не удалось получить геопозицию из чата. Адрес можно указать вручную.');
    }
  }

  Future<void> _openLocation() async {
    final location = _chatLocation;
    if (location == null) return;
    final url = Uri.https('www.google.com', '/maps/search/',
        {'api': '1', 'query': '${location.latitude},${location.longitude}'});
    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication) &&
          mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть карту')));
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть карту')));
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _title,
      _description,
      _address,
      _total,
      _advance,
      _employee
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _pickPhotos() async {
    final source = await showModalBottomSheet<ImageSource>(
        context: context,
        builder: (ctx) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const Icon(Icons.photo_camera_outlined),
                  title: const Text('Снять на камеру'),
                  onTap: () => Navigator.pop(ctx, ImageSource.camera)),
              ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('Выбрать из галереи'),
                  onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
            ])));
    if (source == null || !mounted) return;
    try {
      final picker = ref.read(orderPhotoPickerProvider);
      final List<XFile> selected;
      if (source == ImageSource.camera) {
        final photo = await picker.pickImage(
            source: source, imageQuality: 85, maxWidth: 1920);
        selected = photo == null ? [] : [photo];
      } else {
        selected =
            await picker.pickMultiImage(imageQuality: 85, maxWidth: 1920);
      }
      if (mounted) setState(() => _photos.addAll(selected));
    } catch (_) {
      if (mounted)
        setState(() =>
            _error = 'Не удалось открыть фотографии. Попробуйте ещё раз.');
    }
  }

  void _goToOrders({String message = 'Заказ создан'}) {
    final messenger = ScaffoldMessenger.of(context);
    context.go(AppRoutes.orders);
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _submit() async {
    if (_busy || _formKey.currentState == null) return;
    if (!_formKey.currentState!.validate() ||
        _districtId == null ||
        _workGroup == null ||
        _selectedContact == null) {
      setState(() => _error = 'Заполните обязательные поля');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_createdOrderId == null) {
        final Order created;
        final original = widget.order;
        if (original != null) {
          created = await ref
              .read(backendProvider)
              .editOrder(id: original.id, version: original.version, fields: {
            'title': _title.text.trim(),
            'work_group': _workGroup!.wire,
            'description': _description.text.trim(),
            'district_id': _districtId,
            'address': _address.text.trim(),
            'contact_id': _selectedContact!.id,
            'conversation_id': _selectedContact!.id == original.contact?.id
                ? original.conversationId
                : null,
            'total_amount': parseMoney(_total.text) ?? 0,
            'advance_amount': parseMoney(_advance.text) ?? 0,
            'employee_amount': parseMoney(_employee.text) ?? 0,
          });
        } else {
          created = await ref.read(backendProvider).createOrder(
                title: _title.text,
                workGroup: _workGroup!,
                description: _description.text,
                districtId: _districtId!,
                address: _address.text,
                contactId: _selectedContact!.id,
                conversationId: widget.args != null &&
                        _selectedContact?.id == widget.args!.contact.id
                    ? widget.args!.conversationId
                    : null,
                totalAmount: parseMoney(_total.text) ?? 0,
                advanceAmount: parseMoney(_advance.text) ?? 0,
                employeeAmount: parseMoney(_employee.text) ?? 0,
              );
        }
        _createdOrderId = created.id;
      }
      while (_photos.isNotEmpty) {
        final photo = _photos.first;
        await ref.read(backendProvider).uploadOrderAttachment(
            orderId: _createdOrderId!,
            filePath: photo.path,
            bytes: kIsWeb ? await photo.readAsBytes() : null,
            fileName: photo.name);
        if (!mounted) return;
        setState(() => _photos.removeAt(0));
      }
      if (!mounted) return;
      if (widget.order != null) {
        final messenger = ScaffoldMessenger.of(context);
        context.pop(true);
        messenger
            .showSnackBar(const SnackBar(content: Text('Изменения сохранены')));
      } else {
        _goToOrders();
      }
    } on Problem catch (e) {
      if (mounted)
        setState(() => _error = _createdOrderId == null
            ? e.userMessage
            : 'Заказ создан, но фото не загружены. Нажмите повторную загрузку.');
    } catch (_) {
      if (mounted)
        setState(() => _error = _createdOrderId == null
            ? 'Не удалось создать заказ. Попробуйте ещё раз.'
            : 'Заказ создан, но фото не загружены. Повторите загрузку.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _requiredLabel(String title) => Text.rich(
        TextSpan(text: title, children: const [
          TextSpan(text: ' *', style: TextStyle(color: Colors.red)),
        ]),
      );

  Widget _section(String title, IconData icon, List<Widget> children,
          {bool required = false}) =>
      Card(
        margin: const EdgeInsets.only(bottom: 16),
        elevation: 0,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant)),
        child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Icon(icon,
                        size: 21, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 10),
                    DefaultTextStyle(
                        style: Theme.of(context).textTheme.titleMedium!,
                        child: required ? _requiredLabel(title) : Text(title))
                  ]),
                  const SizedBox(height: 18),
                  ...children,
                ])),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(widget.order == null
                ? 'Новый заказ'
                : 'Редактирование заказа')),
        bottomNavigationBar: SafeArea(
            top: false,
            child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                child: Center(
                    heightFactor: 1,
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 680),
                        child: FilledButton.icon(
                            onPressed: _busy ? null : _submit,
                            icon: _busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white))
                                : const Icon(Icons.check_rounded),
                            label: Text(_busy
                                ? 'Сохранение…'
                                : _createdOrderId != null
                                    ? 'Повторить загрузку фото'
                                    : widget.order == null
                                        ? 'Создать заказ'
                                        : 'Сохранить изменения')))))),
        body: FutureBuilder<List<District>>(
            future: _districts,
            builder: (_, dSnap) => FutureBuilder<List<Contact>>(
                future: _contacts,
                builder: (_, cSnap) {
                  if (dSnap.hasError || cSnap.hasError)
                    return Center(
                        child: TextButton.icon(
                            onPressed: () => setState(() {
                                  final backend = ref.read(backendProvider);
                                  _districts = backend.districts();
                                  _contacts = backend.contacts();
                                }),
                            icon: const Icon(Icons.refresh),
                            label: const Text(
                                'Не удалось загрузить данные. Повторить')));
                  if (!dSnap.hasData || !cSnap.hasData)
                    return const Center(child: CircularProgressIndicator());
                  final districts = [...dSnap.data!];
                  if (widget.order != null &&
                      !districts.any((d) => d.id == widget.order!.district.id))
                    districts.add(widget.order!.district);
                  final contacts = [...cSnap.data!];
                  if (_selectedContact == null &&
                      widget.order?.contact != null) {
                    for (final contact in contacts) {
                      if (contact.id == widget.order!.contact!.id) {
                        _selectedContact = contact;
                        break;
                      }
                    }
                  }
                  final initial = _selectedContact ?? widget.args?.contact;
                  if (initial != null &&
                      !contacts.any((c) => c.id == initial.id))
                    contacts.add(initial);
                  return Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: SingleChildScrollView(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                            child: Form(
                                key: _formKey,
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      _section(
                                          'Клиент',
                                          Icons.person_outline,
                                          [
                                            FormField<Contact>(
                                                key: const ValueKey(
                                                    'order-client-field'),
                                                initialValue: _selectedContact,
                                                validator: (_) =>
                                                    _selectedContact == null
                                                        ? 'Выберите клиента'
                                                        : null,
                                                builder: (field) => Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .stretch,
                                                        children: [
                                                          Material(
                                                              color: Theme.of(
                                                                      context)
                                                                  .colorScheme
                                                                  .surfaceContainerLow,
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          14),
                                                              child: InkWell(
                                                                  key: const ValueKey(
                                                                      'order-client-picker'),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              14),
                                                                  onTap: _busy ||
                                                                          _createdOrderId !=
                                                                              null
                                                                      ? null
                                                                      : () async {
                                                                          final selected = await pickContact(
                                                                              context,
                                                                              contacts,
                                                                              selectedId: _selectedContact?.id,
                                                                              onCreate: _createContact);
                                                                          if (selected != null &&
                                                                              mounted) {
                                                                            setState(() {
                                                                              if (selected.id != _selectedContact?.id) {
                                                                                if (_address.text == _suggestedAddress) _address.clear();
                                                                                _chatLocation = null;
                                                                                _suggestedAddress = null;
                                                                              }
                                                                              _selectedContact = selected;
                                                                            });
                                                                            field.didChange(selected);
                                                                            if (selected.id ==
                                                                                widget.args?.contact.id)
                                                                              _prefillLocation();
                                                                          }
                                                                        },
                                                                  child: Padding(
                                                                      padding: const EdgeInsets.all(14),
                                                                      child: Row(children: [
                                                                        Expanded(
                                                                            child: _selectedContact != null
                                                                                ? ContactIdentity(contact: _selectedContact!)
                                                                                : const Row(children: [
                                                                                    Icon(Icons.person_add_outlined),
                                                                                    SizedBox(width: 12),
                                                                                    Expanded(child: Text('Выбрать клиента'))
                                                                                  ])),
                                                                        const SizedBox(
                                                                            width:
                                                                                8),
                                                                        const Icon(
                                                                            Icons.chevron_right),
                                                                      ])))),
                                                          TextButton.icon(
                                                            icon: const Icon(Icons
                                                                .person_add_alt_1),
                                                            label: const Text(
                                                                'Новый клиент'),
                                                            onPressed: _busy ||
                                                                    _createdOrderId !=
                                                                        null
                                                                ? null
                                                                : () async {
                                                                    final contact =
                                                                        await _createContact(
                                                                            '');
                                                                    if (!mounted ||
                                                                        contact ==
                                                                            null)
                                                                      return;
                                                                    setState(
                                                                        () {
                                                                      if (_address
                                                                              .text ==
                                                                          _suggestedAddress)
                                                                        _address
                                                                            .clear();
                                                                      _chatLocation =
                                                                          null;
                                                                      _suggestedAddress =
                                                                          null;
                                                                      _selectedContact =
                                                                          contact;
                                                                    });
                                                                    field.didChange(
                                                                        contact);
                                                                  },
                                                          ),
                                                          if (field.hasError)
                                                            Padding(
                                                                padding:
                                                                    const EdgeInsets
                                                                        .only(
                                                                        top: 8),
                                                                child: Text(
                                                                    field
                                                                        .errorText!,
                                                                    style: TextStyle(
                                                                        color: Theme.of(context)
                                                                            .colorScheme
                                                                            .error))),
                                                        ])),
                                            if (widget.args != null &&
                                                _selectedContact?.id ==
                                                    widget.args!.contact.id)
                                              const Padding(
                                                  padding:
                                                      EdgeInsets.only(top: 12),
                                                  child: Row(children: [
                                                    Icon(
                                                        Icons
                                                            .chat_bubble_outline,
                                                        size: 16),
                                                    SizedBox(width: 8),
                                                    Expanded(
                                                        child: Text(
                                                            'Заказ будет связан с этим чатом'))
                                                  ])),
                                          ],
                                          required: true),
                                      _section('Что нужно сделать',
                                          Icons.assignment_outlined, [
                                        DropdownButtonFormField<MasterGroup>(
                                            key: const ValueKey(
                                                'order-work-group-field'),
                                            value: _workGroup,
                                            isExpanded: true,
                                            items: MasterGroup.values
                                                .map((group) => DropdownMenuItem(
                                                    value: group,
                                                    child: Text(group.label)))
                                                .toList(),
                                            onChanged: _busy ||
                                                    _createdOrderId != null ||
                                                    (widget.order != null &&
                                                        widget.order!.status !=
                                                            OrderStatus
                                                                .newOrder)
                                                ? null
                                                : (value) => setState(
                                                    () => _workGroup = value),
                                            validator: (value) => value == null
                                                ? 'Выберите группу мастеров'
                                                : null,
                                            decoration: InputDecoration(
                                                label: _requiredLabel(
                                                    'Группа мастеров'))),
                                        const SizedBox(height: 16),
                                        TextFormField(
                                            enabled: !_busy &&
                                                _createdOrderId == null,
                                            controller: _title,
                                            textCapitalization:
                                                TextCapitalization.sentences,
                                            decoration: InputDecoration(
                                                label: _requiredLabel(
                                                    'Название заказа'),
                                                hintText:
                                                    'Например, установка или ремонт'),
                                            validator: (v) =>
                                                (v ?? '').trim().length < 3
                                                    ? 'Минимум 3 символа'
                                                    : null),
                                        const SizedBox(height: 16),
                                        TextFormField(
                                            enabled: !_busy &&
                                                _createdOrderId == null,
                                            controller: _description,
                                            minLines: 2,
                                            maxLines: 4,
                                            decoration: const InputDecoration(
                                                labelText: 'Описание',
                                                hintText:
                                                    'Детали и пожелания клиента')),
                                      ]),
                                      _section('Где выполнить',
                                          Icons.location_on_outlined, [
                                        DropdownButtonFormField<int>(
                                            value: _districtId,
                                            isExpanded: true,
                                            items: districts
                                                .map((d) => DropdownMenuItem(
                                                    value: d.id,
                                                    child: Text(d.name,
                                                        overflow: TextOverflow
                                                            .ellipsis)))
                                                .toList(),
                                            onChanged: _busy ||
                                                    _createdOrderId != null
                                                ? null
                                                : (value) => setState(
                                                    () => _districtId = value),
                                            validator: (value) => value == null
                                                ? 'Выберите район'
                                                : null,
                                            decoration: InputDecoration(
                                                label:
                                                    _requiredLabel('Район'))),
                                        const SizedBox(height: 16),
                                        if (_chatLocation != null) ...[
                                          ListTile(
                                            contentPadding: EdgeInsets.zero,
                                            leading: const Icon(
                                                Icons.location_on_outlined),
                                            title: const Text(
                                                'Последняя геопозиция из чата'),
                                            subtitle: Text(
                                                '${_chatLocation!.latitude!.toStringAsFixed(6)}, ${_chatLocation!.longitude!.toStringAsFixed(6)}',
                                                textDirection:
                                                    TextDirection.ltr),
                                            trailing: IconButton(
                                                tooltip: 'Открыть на карте',
                                                onPressed: _openLocation,
                                                icon: const Icon(
                                                    Icons.open_in_new)),
                                          ),
                                          const SizedBox(height: 12),
                                        ],
                                        TextFormField(
                                            enabled: !_busy &&
                                                _createdOrderId == null,
                                            key: const ValueKey(
                                                'order-address-field'),
                                            controller: _address,
                                            textCapitalization:
                                                TextCapitalization.sentences,
                                            maxLines: 2,
                                            decoration: const InputDecoration(
                                                labelText: 'Адрес',
                                                hintText:
                                                    'Улица, дом, квартира'),
                                            validator: (v) {
                                              final value = (v ?? '').trim();
                                              return value.isNotEmpty &&
                                                      value.length < 3
                                                  ? 'Введите адрес полностью'
                                                  : null;
                                            }),
                                      ]),
                                      _section('Фотографии',
                                          Icons.photo_library_outlined, [
                                        if (_photos.isNotEmpty)
                                          Wrap(
                                              spacing: 10,
                                              runSpacing: 10,
                                              children: [
                                                for (final photo in _photos)
                                                  SizedBox(
                                                      width: 96,
                                                      height: 96,
                                                      child: Stack(
                                                          fit: StackFit.expand,
                                                          children: [
                                                            ClipRRect(
                                                                borderRadius:
                                                                    BorderRadius
                                                                        .circular(
                                                                            12),
                                                                child: Image.file(
                                                                    File(photo
                                                                        .path),
                                                                    fit: BoxFit
                                                                        .cover,
                                                                    errorBuilder: (_,
                                                                            __,
                                                                            ___) =>
                                                                        const Icon(
                                                                            Icons.image_outlined))),
                                                            Positioned(
                                                                top: 0,
                                                                right: 0,
                                                                child: IconButton.filled(
                                                                    tooltip:
                                                                        'Убрать фото',
                                                                    onPressed: _busy
                                                                        ? null
                                                                        : () => setState(() =>
                                                                            _photos.remove(
                                                                                photo)),
                                                                    icon: const Icon(
                                                                        Icons
                                                                            .close,
                                                                        size:
                                                                            18))),
                                                          ])),
                                              ]),
                                        OutlinedButton.icon(
                                            onPressed:
                                                _busy || _createdOrderId != null
                                                    ? null
                                                    : _pickPhotos,
                                            icon: const Icon(Icons
                                                .add_photo_alternate_outlined),
                                            label: const Text('Добавить фото')),
                                        if (_createdOrderId != null && !_busy)
                                          TextButton(
                                              onPressed: () => _goToOrders(
                                                  message:
                                                      'Заказ создан. Оставшиеся фото можно добавить в карточке.'),
                                              child: const Text(
                                                  'Перейти к заказам без оставшихся фото')),
                                      ]),
                                      Card(
                                          margin:
                                              const EdgeInsets.only(bottom: 16),
                                          elevation: 0,
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(20),
                                              side: BorderSide(
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .outlineVariant)),
                                          clipBehavior: Clip.antiAlias,
                                          child: ExpansionTile(
                                              leading: Icon(
                                                  Icons.payments_outlined,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .primary),
                                              title: const Text(
                                                  'Стоимость и оплата'),
                                              childrenPadding:
                                                  const EdgeInsets.fromLTRB(
                                                      18, 0, 18, 18),
                                              children: [
                                                MoneyField(
                                                    controller: _total,
                                                    label: 'Итоговая сумма'),
                                                const SizedBox(height: 16),
                                                MoneyField(
                                                    controller: _advance,
                                                    label: 'Аванс'),
                                                const SizedBox(height: 16),
                                                MoneyField(
                                                    controller: _employee,
                                                    label: 'Сумма сотрудника'),
                                                const SizedBox(height: 12),
                                                const Text(
                                                    'Сотруднику доступна только его сумма.'),
                                              ])),
                                      if (_error != null)
                                        Padding(
                                            padding: const EdgeInsets.only(
                                                bottom: 12),
                                            child: Text(_error!,
                                                style: TextStyle(
                                                    color: Theme.of(context)
                                                        .colorScheme
                                                        .error))),
                                    ])))),
                  );
                })),
      );
}
