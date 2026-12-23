import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/core/theme/sage_theme.dart';
import 'package:sielto/domain/value/enums.dart';
import 'package:sielto/features/incomes/schedule_editor.dart';

void main() {
  testWidgets('a screen reader hears which schedule type is chosen', (
    WidgetTester tester,
  ) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: SageTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            child: ScheduleEditor(
              draft: const ScheduleDraft(type: ScheduleType.dateRange),
              onChanged: (ScheduleDraft _) {},
            ),
          ),
        ),
      ),
    );

    for (final ScheduleType type in ScheduleType.values) {
      expect(
        tester.getSemantics(
          find.bySemanticsLabel('schedule.${type.name}.name'),
        ),
        isSemantics(
          isButton: true,
          isSelected: type == ScheduleType.dateRange,
          isInMutuallyExclusiveGroup: true,
          hasTapAction: true,
        ),
        reason: type.name,
      );
    }
    handle.dispose();
  });
}
