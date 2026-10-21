import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/router.dart';
import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';
import '../../design_system/widgets/phone_field.dart';

class OtpArgs {
  const OtpArgs(
      {required this.phone,
      required this.purpose,
      required this.challengeId,
      this.debugCode});
  final String phone;
  final String purpose; // login | activate | reset_password
  final String challengeId;
  final String? debugCode;
}

class OtpScreen extends ConsumerStatefulWidget {
  const OtpScreen({super.key, required this.args});
  final OtpArgs args;

  @override
  ConsumerState<OtpScreen> createState() => _OtpScreenState();
}

class _OtpScreenState extends ConsumerState<OtpScreen> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _verify() async {
    if (_code.text.length != 6) {
      setState(() => _error = 'Введите 6 цифр');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final backend = ref.read(backendProvider);
      final resp = await backend.otpVerify(
          challengeId: widget.args.challengeId, code: _code.text);
      if (!mounted) return;
      if (resp['password_setup_token'] != null) {
        context.pushReplacement(AppRoutes.setPassword, extra: {
          'token': resp['password_setup_token'] as String,
          'phone': widget.args.phone,
        });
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Код подтверждения')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Мы отправили код в WhatsApp',
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 6),
                  Text('на номер ${widget.args.phone}',
                      style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: AppSpacing.l),
                  CodeInput(controller: _code, onSubmit: (_) => _verify()),
                  if (widget.args.debugCode != null) ...[
                    const SizedBox(height: AppSpacing.m),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.warningSoft,
                        borderRadius: BorderRadius.circular(AppRadii.small),
                      ),
                      child: Text('Demo-код: ${widget.args.debugCode}',
                          style: const TextStyle(
                              color: AppColors.warning,
                              fontWeight: FontWeight.w800)),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: AppSpacing.m),
                    Text(_error!,
                        style: const TextStyle(color: AppColors.danger)),
                  ],
                  const SizedBox(height: AppSpacing.l),
                  FilledButton(
                    onPressed: _busy ? null : _verify,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Подтвердить'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
