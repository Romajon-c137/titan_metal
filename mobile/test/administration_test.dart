import 'package:custom_messenger/core/data/backend_provider.dart';
import 'package:custom_messenger/features/administration/administration_screen.dart';
import 'package:custom_messenger/design_system/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/fake_backend.dart';

class _AdminBackend extends FakeBackend {
  final writes = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> administrationRead(String path) async => {
        'results': [
          {
            'id': 1,
            'full_name': 'Администратор',
            'phone': '+996700000001',
            'role': 'admin',
            'work_group': 'primary',
            'is_active': true,
          },
          {
            'id': 2,
            'full_name': 'Мастер',
            'phone': '+996700000002',
            'role': 'employee',
            'work_group': 'workshop',
            'is_active': true,
          },
        ],
      };

  @override
  Future<Map<String, dynamic>> administrationWrite(
      String path, Map<String, dynamic> fields,
      {bool create = false}) async {
    writes.add({'path': path, 'fields': fields, 'create': create});
    return {'id': 77, ...fields};
  }
}

void main() {
  Future<_AdminBackend> open(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final backend = _AdminBackend();
    await tester.runAsync(() => backend.login(
        phone: '+996700000001',
        password: 'admin1234',
        deviceId: 'demo-device'));
    await tester.pumpWidget(ProviderScope(
        overrides: [backendProvider.overrideWithValue(backend)],
        child: MaterialApp(
            theme: buildLightTheme(),
            home: Builder(
                builder: (ctx) => Scaffold(
                    body: TextButton(
                        onPressed: () => Navigator.of(ctx).push<bool>(
                            MaterialPageRoute(builder: (_) => page)),
                        child: const Text('Открыть')))))));
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();
    return backend;
  }

  testWidgets('company can save with optional phone empty', (tester) async {
    final backend = await open(
        tester,
        AdminFormScreen.company({
          'id': 1,
          'name': 'Company',
          'phone': '',
          'email': '',
          'address': '',
          'description': '',
          'timezone': 'Asia/Bishkek'
        }));
    await tester.enterText(find.byType(TextFormField).first, 'Наша компания');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(backend.writes.single['path'], 'company');
    expect(backend.writes.single['fields']['name'], 'Наша компания');
    expect(backend.writes.single['fields']['phone'], '');
    expect(find.text('Открыть'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('new staff requires a password and saves employee role',
      (tester) async {
    final backend = await open(tester, AdminFormScreen.staff(null));
    expect(find.text('Должность'), findsNothing);
    expect(find.text('Заметка администратора'), findsNothing);
    expect(find.text('Добавить фото'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Новый сотрудник');
    await tester.enterText(fields.at(1), '+996700000011');
    await tester.enterText(fields.at(2), '30');
    await tester.enterText(fields.at(3), '8');
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(backend.writes, isEmpty);
    final password = fields.last;
    await tester.ensureVisible(password);
    await tester.enterText(password, 'StaffPass!2026');
    tester.testTextInput.hide();
    await tester.pump();
    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();
    expect(backend.writes.single['path'], 'team');
    expect(backend.writes.single['create'], true);
    expect(backend.writes.single['fields']['role'], 'employee');
    expect(backend.writes.single['fields']['age'], 30);
    expect(backend.writes.single['fields']['experience_years'], 8);
    expect(backend.writes.single['fields']['password'], 'StaffPass!2026');
    expect(find.text('Открыть'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('staff list shows roles without internal work groups',
      (tester) async {
    await open(tester, const AdminListScreen(kind: 'team'));
    expect(find.text('Администратор'), findsWidgets);
    expect(find.text('Сотрудник'), findsOneWidget);
    expect(find.text('Мастера Цеха'), findsNothing);
    expect(find.textContaining('Доступ открыт'), findsNothing);
    expect(find.textContaining('Доступ отключён'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
