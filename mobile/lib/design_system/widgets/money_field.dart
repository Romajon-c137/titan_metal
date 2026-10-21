import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

/// Ввод денежной суммы в сомах. Разделяет тысячи пробелами прямо в поле.
class MoneyField extends StatefulWidget {
  const MoneyField(
      {super.key, required this.controller, required this.label, this.hint});
  final TextEditingController controller;
  final String label;
  final String? hint;

  @override
  State<MoneyField> createState() => _MoneyFieldState();
}

class _MoneyFieldState extends State<MoneyField> {
  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: widget.controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: false),
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        _ThousandsFormatter()
      ],
      decoration: InputDecoration(
        labelText: widget.label,
        hintText: widget.hint,
        prefixIcon: const Icon(Icons.payments_outlined),
        suffixText: 'сом',
      ),
    );
  }
}

class _ThousandsFormatter extends TextInputFormatter {
  final _fmt = NumberFormat('#,###', 'ru_RU');
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final digits = newValue.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return newValue.copyWith(text: '');
    final n = int.parse(digits);
    final formatted = _fmt.format(n).replaceAll(',', ' ');
    return TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length));
  }
}

int? parseMoney(String value) {
  final digits = value.replaceAll(RegExp(r'\D'), '');
  if (digits.isEmpty) return null;
  return int.tryParse(digits);
}

String formatMoney(num? value) {
  if (value == null) return '—';
  return '${NumberFormat('#,###', 'ru_RU').format(value).replaceAll(',', ' ')} сом';
}
