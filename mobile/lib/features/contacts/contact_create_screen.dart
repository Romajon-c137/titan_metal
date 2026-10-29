import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/data/backend.dart';
import '../../core/data/backend_provider.dart';
import '../../core/errors/problem.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/phone_field.dart';

class ContactCreateScreen extends ConsumerStatefulWidget {
  const ContactCreateScreen(
      {super.key,
      this.initialName = '',
      this.initialPhone = '',
      this.returnContact = false});
  final String initialName, initialPhone;
  final bool returnContact;
  @override
  ConsumerState<ContactCreateScreen> createState() =>
      _ContactCreateScreenState();
}

class _ContactCreateScreenState extends ConsumerState<ContactCreateScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _phone = TextEditingController();
  bool _busy = false;
  bool _checkingWhatsApp = false;
  int _whatsAppCheckGeneration = 0;
  Timer? _whatsAppDebounce;
  WhatsAppAvailability? _whatsAppAvailability;
  String? _error;
  @override
  void initState() {
    super.initState();
    _name.text = widget.initialName;
    _phone.text = widget.initialPhone;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _phone.text.isNotEmpty) _phoneChanged(_phone.text);
    });
  }

  @override
  void dispose() {
    _whatsAppDebounce?.cancel();
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _phoneChanged(String value) {
    _whatsAppDebounce?.cancel();
    final generation = ++_whatsAppCheckGeneration;
    setState(() {
      _whatsAppAvailability = null;
      _checkingWhatsApp = false;
    });
    final digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 9) return;
    _whatsAppDebounce = Timer(const Duration(milliseconds: 700),
        () => _checkWhatsApp(digits, generation));
  }

  Future<void> _checkWhatsApp(String expectedDigits, int generation) async {
    setState(() => _checkingWhatsApp = true);
    try {
      final result =
          await ref.read(backendProvider).checkWhatsApp(_phone.text.trim());
      if (!mounted ||
          generation != _whatsAppCheckGeneration ||
          expectedDigits != _phone.text.replaceAll(RegExp(r'\D'), '')) return;
      setState(() => _whatsAppAvailability = result.availability);
    } catch (_) {
      if (!mounted ||
          generation != _whatsAppCheckGeneration ||
          expectedDigits != _phone.text.replaceAll(RegExp(r'\D'), '')) return;
      setState(() => _whatsAppAvailability = WhatsAppAvailability.unknown);
    } finally {
      if (mounted && generation == _whatsAppCheckGeneration) {
        setState(() => _checkingWhatsApp = false);
      }
    }
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    _whatsAppDebounce?.cancel();
    final checkGeneration = ++_whatsAppCheckGeneration;
    setState(() {
      _busy = true;
      _error = null;
      _checkingWhatsApp = true;
    });
    try {
      WhatsAppAvailability availability;
      try {
        final result =
            await ref.read(backendProvider).checkWhatsApp(_phone.text.trim());
        availability = result.availability;
      } catch (_) {
        availability = WhatsAppAvailability.unknown;
      }
      if (!mounted || checkGeneration != _whatsAppCheckGeneration) return;
      setState(() {
        _whatsAppAvailability = availability;
        _checkingWhatsApp = false;
      });
      final contact = await ref.read(backendProvider).createContact(
          displayName: _name.text.trim(),
          phone: _phone.text,
          note: '',
          createWhatsappChat: availability == WhatsAppAvailability.available);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context, widget.returnContact ? contact : true);
      messenger.showSnackBar(const SnackBar(content: Text('Контакт добавлен')));
    } on Problem catch (e) {
      if (mounted)
        setState(() => _error = e.errors?.values
                .expand((v) => v)
                .map((e) => e.message)
                .join('\n') ??
            e.userMessage);
    } catch (_) {
      if (mounted)
        setState(() => _error =
            'Не удалось сохранить контакт. Проверьте соединение и повторите.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Добавить контакт')),
      bottomNavigationBar: SafeArea(
          top: false,
          child: Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                  heightFactor: 1,
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 680),
                      child: FilledButton(
                          onPressed: _busy ? null : _save,
                          child: Text(
                              _busy ? 'Сохранение…' : 'Сохранить контакт')))))),
      body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Card(
                      child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Form(
                              key: _form,
                              child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text('Данные клиента',
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium),
                                    const SizedBox(height: 18),
                                    TextFormField(
                                        controller: _name,
                                        enabled: !_busy,
                                        maxLength: 120,
                                        decoration: const InputDecoration(
                                            labelText: 'Имя клиента',
                                            counterText: ''),
                                        validator: (v) =>
                                            (v ?? '').trim().isEmpty
                                                ? 'Введите имя'
                                                : null),
                                    const SizedBox(height: 16),
                                    PhoneField(
                                        controller: _phone,
                                        enabled: !_busy,
                                        onChanged: _phoneChanged),
                                    if (_checkingWhatsApp) ...[
                                      const SizedBox(height: 10),
                                      const Row(children: [
                                        SizedBox.square(
                                            dimension: 16,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2)),
                                        SizedBox(width: 10),
                                        Text('Проверяем WhatsApp…')
                                      ])
                                    ] else if (_whatsAppAvailability ==
                                        WhatsAppAvailability.unavailable) ...[
                                      const SizedBox(height: 10),
                                      Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 11),
                                          decoration: BoxDecoration(
                                              color: AppColors.dangerSoft,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                  color: AppColors.danger)),
                                          child: const Row(children: [
                                            Icon(Icons.error_outline,
                                                color: AppColors.danger),
                                            SizedBox(width: 10),
                                            Expanded(
                                                child: Text(
                                                    'WhatsApp по этому номеру не найден',
                                                    style: TextStyle(
                                                        color: AppColors.danger,
                                                        fontWeight:
                                                            FontWeight.w800)))
                                          ]))
                                    ] else if (_whatsAppAvailability ==
                                        WhatsAppAvailability.available) ...[
                                      const SizedBox(height: 10),
                                      Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 11),
                                          decoration: BoxDecoration(
                                              color: AppColors.successSoft,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                  color: AppColors.success)),
                                          child: const Row(children: [
                                            Icon(Icons.check_circle_outline,
                                                color: AppColors.success),
                                            SizedBox(width: 10),
                                            Text('WhatsApp найден',
                                                style: TextStyle(
                                                    color: AppColors.success,
                                                    fontWeight:
                                                        FontWeight.w800))
                                          ]))
                                    ],
                                    const SizedBox(height: 16),
                                    if (_error != null) ...[
                                      const SizedBox(height: 16),
                                      Text(_error!,
                                          style: TextStyle(
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .error))
                                    ],
                                  ]))))))));
}
