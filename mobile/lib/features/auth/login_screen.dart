import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/token_storage.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/phone_field.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final backend = ref.read(backendProvider);
      final deviceId = await ref.read(tokenStorageProvider).ensureDeviceId();
      final result = await backend.login(
          phone: '+996${_phone.text}',
          password: _password.text,
          deviceId: deviceId);
      if (!mounted) return;
      if (result is Map<String, dynamic> && result['challenge_id'] != null) {
        setState(() => _error =
            'Вход по коду временно недоступен. Обратитесь к администратору.');
      } else if (backend.currentMe != null) {
        TextInput.finishAutofillContext();
        ref.read(sessionControllerProvider.notifier).setMe(backend.currentMe!);
      } else {
        setState(
            () => _error = 'Не удалось завершить вход. Попробуйте ещё раз.');
      }
    } on Problem catch (e) {
      if (mounted) setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                  child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Header(),
                    const SizedBox(height: AppSpacing.xl),
                    PhoneField(
                        controller: _phone,
                        enabled: !_busy,
                        fixedKyrgyzPrefix: true),
                    const SizedBox(height: AppSpacing.m),
                    TextFormField(
                      controller: _password,
                      obscureText: !_showPassword,
                      enabled: !_busy,
                      autofillHints: const [AutofillHints.password],
                      textInputAction: TextInputAction.done,
                      onFieldSubmitted: (_) {
                        if (!_busy) _submit();
                      },
                      decoration: InputDecoration(
                        labelText: 'Пароль',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: _showPassword
                              ? 'Скрыть пароль'
                              : 'Показать пароль',
                          onPressed: () =>
                              setState(() => _showPassword = !_showPassword),
                          icon: Icon(_showPassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined),
                        ),
                      ),
                      validator: (v) =>
                          (v ?? '').isNotEmpty ? null : 'Введите пароль',
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.m),
                      Text(_error!,
                          style: const TextStyle(color: AppColors.danger)),
                    ],
                    const SizedBox(height: AppSpacing.l),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy ? const _Loading() : const Text('Войти'),
                    ),
                    const SizedBox(height: AppSpacing.l),
                    Text(
                        'Введите свой номер и пароль, выданный администратором. Код из SMS не нужен.',
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
              )),
            ),
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();
  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
              color: AppColors.primarySoft,
              borderRadius: BorderRadius.circular(20)),
          child:
              const Icon(Icons.chat_bubble, color: AppColors.primary, size: 32),
        ),
        const SizedBox(height: 14),
        Text('Titan Metal', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 4),
        Text('Внутренняя CRM компании',
            style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) => const SizedBox(
      height: 20,
      width: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white));
}
