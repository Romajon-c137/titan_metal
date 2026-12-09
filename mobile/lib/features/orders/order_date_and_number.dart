import 'package:intl/intl.dart';

import '../../core/models/models.dart';
import '../../core/time/bishkek_time.dart';

final _dayMonth = DateFormat('dd.MM');

String orderDateAndNumber(Order order) {
  final date = _dayMonth.format(bishkekTime(order.createdAt));
  final number = order.number.toString().padLeft(4, '0');
  return '$date | $number#';
}
