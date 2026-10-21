import 'package:custom_messenger/core/models/models.dart';
import 'package:custom_messenger/design_system/tokens.dart';
import 'package:custom_messenger/design_system/widgets/master_group_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('master groups use blue, pink and orange badges', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            MasterGroupBadge(group: MasterGroup.primary),
            MasterGroupBadge(group: MasterGroup.street),
            MasterGroupBadge(group: MasterGroup.workshop),
          ],
        ),
      ),
    ));

    Color background(MasterGroup group) {
      final widget = tester.widget<Container>(
          find.byKey(ValueKey('master-group-${group.wire}')));
      return (widget.decoration! as BoxDecoration).color!;
    }

    expect(background(MasterGroup.primary), AppColors.primarySoft);
    expect(background(MasterGroup.street), AppColors.streetGroupSoft);
    expect(background(MasterGroup.workshop), AppColors.workshopGroupSoft);
    expect(find.text('Основные мастера'), findsOneWidget);
    expect(find.text('Уличный мастер'), findsOneWidget);
    expect(find.text('Мастера Цеха'), findsOneWidget);
  });
}
