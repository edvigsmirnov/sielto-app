import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/incomes/anchor_help.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  testWidgets('on a phone the anchor income is explained in a sheet', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(412, 915)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      testApp(
        home: Scaffold(
          body: Builder(
            builder: (BuildContext _) => TitledInfoButton(anchorInfo()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('What is an anchor income?'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('The income that starts a period'),
      ),
      findsOneWidget,
    );
  });
}
