import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors/problem.dart';
import '../../core/data/backend_provider.dart';
import '../../core/session/session_controller.dart';
import '../../design_system/tokens.dart';

class SetPasswordScreen extends ConsumerStatefulWidget {
  const SetPasswordScreen(
      {super.key, required this.token, required this.phone});
  final String token;
  final String phone;

  @override
  ConsumerState<SetPasswordScreen> createState() => _SetPasswordScreenState();
}

class _SetPasswordScreenState extends ConsumerState<SetPasswordScreen> {
  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _submit() async {
    if (_p1.text != _p2.text) {
      setState(() => _error = 'Пароли не совпадают');
      return;
    }
    if (_p1.text.length < 8) {
      setState(() => _error = 'Минимум 8 символов');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(backendProvider)
          .passwordSet(token: widget.token, password: _p1.text);
      final me = ref.read(backendProvider).currentMe;
      if (me != null) ref.read(sessionControllerProvider.notifier).setMe(me);
    } on Problem catch (e) {
      setState(() => _error = e.userMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Задайте пароль')),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Придумайте пароль для входа',
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: 4),
                  Text('${widget.phone} · минимум 8 символов',
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: AppSpacing.l),
                  TextField(
                    controller: _p1,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Пароль'),
                  ),
                  const SizedBox(height: AppSpacing.m),
                  TextField(
                    controller: _p2,
                    obscureText: true,
                    decoration:
                        const InputDecoration(labelText: 'Повторите пароль'),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: AppSpacing.m),
                    Text(_error!,
                        style: const TextStyle(color: AppColors.danger)),
                  ],
                  const SizedBox(height: AppSpacing.l),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Text('Готово'),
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
