import 'package:custom_messenger/core/time/bishkek_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('UTC instants are always displayed as Bishkek UTC+6', () {
    final utc = DateTime.parse('2026-11-22T09:46:37Z');
    final bishkek = bishkekTime(utc);

    expect(bishkek.year, 2026);
    expect(bishkek.month, 11);
    expect(bishkek.day, 22);
    expect(bishkek.hour, 15);
    expect(bishkek.minute, 46);
    expect(bishkek.second, 37);
  });
}
