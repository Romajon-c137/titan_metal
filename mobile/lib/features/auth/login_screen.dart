import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/fake/fake_backend.dart';
import '../../core/session/session_controller.dart';
import '../../core/session/token_storage.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/phone_field.dart';
import 'otp_screen.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _phone = TextEditingController(text: '+996 700 000 001');
  final _password = TextEditingController(text: 'admin1234');
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final backend = ref.read(fakeBackendProvider);
      final deviceId = await ref.read(tokenStorageProvider).ensureDeviceId();
      final result = await backend.login(phone: _phone.text, password: _password.text, deviceId: deviceId);
      if (!mounted) return;
      if (result is Map<String, dynamic> && result['challenge_id'] != null) {
        context.push(AppRoutes.otp, extra: OtpArgs(
          phone: _phone.text,
          purpose: 'login',
          challengeId: result['challenge_id'] as String,
          debugCode: result['debug_code'] as String?,
        ));
      } else {
        final me = backend.currentMe!;
        ref.read(sessionControllerProvider.notifier).setMe(me);
      }
    } on Problem catch (e) {
      setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startActivation() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final backend = ref.read(fakeBackendProvider);
      final deviceId = await ref.read(tokenStorageProvider).ensureDeviceId();
      final resp = await backend.otpRequest(phone: _phone.text, purpose: 'activate', deviceId: deviceId);
      if (!mounted) return;
      context.push(AppRoutes.otp, extra: OtpArgs(
        phone: _phone.text,
        purpose: 'activate',
        challengeId: resp['challenge_id'] as String,
        debugCode: resp['debug_code'] as String?,
      ));
    } on Problem catch (e) {
      setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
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
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Header(),
                    const SizedBox(height: AppSpacing.xl),
                    PhoneField(controller: _phone),
                    const SizedBox(height: AppSpacing.m),
                    TextFormField(
                      controller: _password,
                      obscureText: true,
                      decoration: const InputDecoration(labelText: 'Пароль', prefixIcon: Icon(Icons.lock_outline)),
                      validator: (v) => (v ?? '').length >= 4 ? null : 'Введите пароль',
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: AppSpacing.m),
                      Text(_error!, style: const TextStyle(color: AppColors.danger)),
                    ],
                    const SizedBox(height: AppSpacing.l),
                    FilledButton(
                      onPressed: _busy ? null : _submit,
                      child: _busy ? const _Loading() : const Text('Войти'),
                    ),
                    const SizedBox(height: AppSpacing.s),
                    TextButton(onPressed: _busy ? null : _startActivation, child: const Text('Первый вход — получить код')),
                    const SizedBox(height: AppSpacing.l),
                    const _DemoHint(),
                  ],
                ),
              ),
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
          decoration: BoxDecoration(color: AppColors.primarySoft, borderRadius: BorderRadius.circular(20)),
          child: const Icon(Icons.chat_bubble, color: AppColors.primary, size: 32),
        ),
        const SizedBox(height: 14),
        Text('Custom Messenger', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 4),
        Text('Внутренняя CRM компании', style: Theme.of(context).textTheme.bodyMedium),
      ],
    );
  }
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) =>
      const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white));
}

class _DemoHint extends StatelessWidget {
  const _DemoHint();
  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.m),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(AppRadii.medium),
        border: Border.all(color: AppColors.line),
      ),
      child: DefaultTextStyle(
        style: style!,
        child: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Demo-логины:', style: TextStyle(fontWeight: FontWeight.w700)),
            SizedBox(height: 4),
            Text('admin • +996 700 000 001 / admin1234'),
            Text('сотрудник 1 • +996 700 000 002 / employee1'),
            Text('сотрудник 2 • +996 700 000 003 / employee2'),
            SizedBox(height: 6),
            Text('Код подтверждения в demo — 123456'),
          ],
        ),
      ),
    );
  }
}
