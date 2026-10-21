import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class PhoneField extends StatelessWidget {
  const PhoneField(
      {super.key,
      required this.controller,
      this.label = 'Номер телефона',
      this.enabled = true,
      this.fixedKyrgyzPrefix = false,
      this.required = true,
      this.focusNode,
      this.onChanged});

  final TextEditingController controller;
  final String label;
  final bool enabled;
  final bool fixedKyrgyzPrefix;
  final bool required;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      onChanged: onChanged,
      keyboardType: TextInputType.phone,
      inputFormatters: [
        if (fixedKyrgyzPrefix)
          _KyrgyzNumberFormatter()
        else ...[
          FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s()-]')),
          LengthLimitingTextInputFormatter(24),
        ],
      ],
      decoration: InputDecoration(
        labelText: label,
        hintText: fixedKyrgyzPrefix ? '555 123 456' : '+996 555 123 456',
        prefixIcon: fixedKyrgyzPrefix
            ? const Padding(
                padding: EdgeInsets.only(left: 14, right: 10),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.phone_outlined),
                  SizedBox(width: 10),
                  Text('+996', style: TextStyle(fontWeight: FontWeight.w700)),
                ]),
              )
            : const Icon(Icons.phone_outlined),
      ),
      autofillHints: const [AutofillHints.telephoneNumber],
      validator: (v) {
        final digits = (v ?? '').replaceAll(RegExp(r'\D'), '');
        if (!required && digits.isEmpty) return null;
        if (fixedKyrgyzPrefix && digits.length != 9) {
          return 'Введите 9 цифр номера';
        }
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
      style: Theme.of(context)
          .textTheme
          .headlineLarge
          ?.copyWith(letterSpacing: 14),
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(6)
      ],
      decoration: const InputDecoration(hintText: '••••••'),
      onFieldSubmitted: onSubmit,
      autofocus: true,
      validator: (v) => (v ?? '').length == 6 ? null : 'Введите 6 цифр',
    );
  }
}

class _KyrgyzNumberFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    String normalize(String value) {
      var digits = value.replaceAll(RegExp(r'\D'), '');
      if (digits.startsWith('996') &&
          (value.trimLeft().startsWith('+') || digits.length > 9)) {
        digits = digits.substring(3);
      }
      digits = digits.replaceFirst(RegExp(r'^0+'), '');
      return digits.length > 9 ? digits.substring(0, 9) : digits;
    }

    final text = normalize(newValue.text);
    final cursor = newValue.selection.extentOffset;
    final offset = cursor < 0
        ? text.length
        : normalize(newValue.text.substring(0, cursor))
            .length
            .clamp(0, text.length);
    return TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: offset));
  }
}
