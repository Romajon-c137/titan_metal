import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PhoneField extends StatelessWidget {
  const PhoneField({super.key, required this.controller, this.label = 'Номер телефона', this.enabled = true});

  final TextEditingController controller;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      enabled: enabled,
      keyboardType: TextInputType.phone,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s()-]')),
        LengthLimitingTextInputFormatter(24),
      ],
      decoration: InputDecoration(
        labelText: label,
        hintText: '+996 555 123 456',
        prefixIcon: const Icon(Icons.phone_outlined),
      ),
      autofillHints: const [AutofillHints.telephoneNumber],
      validator: (v) {
        final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
        if (digits.length < 9) return 'Введите номер полностью';
        return null;
      },
    );
  }
}

class CodeInput extends StatelessWidget {
  const CodeInput({super.key, required this.controller, this.onSubmit});

  final TextEditingController controller;
  final ValueChanged<String>? onSubmit;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.headlineLarge?.copyWith(letterSpacing: 14),
      inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
      decoration: const InputDecoration(hintText: '••••••'),
      onFieldSubmitted: onSubmit,
      autofocus: true,
      validator: (v) => (v ?? '').length == 6 ? null : 'Введите 6 цифр',
    );
  }
}
