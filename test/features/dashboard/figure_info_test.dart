import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/features/dashboard/figure_info.dart';
import 'package:sielto/features/help/help_page.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  testWidgets('a small phone with large text reaches the end of a figure\'s '
      'explanation', (WidgetTester tester) async {
    const Size phone = Size(360, 640);
    tester.view.physicalSize = phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      testApp(
        textScale: 1.3,
        home: Scaffold(
          body: InfoButton(
            FigureInfo(
              title: 'Free money',
              what: tr('info.leftFlow'),
              topic: HelpTopic.figures,
              sum: const <SumLine>[
                SumLine('', r'$1,000.00', 'you have now'),
                SumLine('+', r'$200.00', 'more coming in'),
                SumLine('−', r'$1,500.00', 'planned'),
                SumLine('=', r'$300.00', 'short'),
              ],
              note: tr('info.balanceNote'),
              advice: tr('info.lastsAdvice'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InfoButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final Finder help = find.text('More in Help');
    await tester.ensureVisible(help);
    await tester.pumpAndSettle();
    expect(tester.getRect(help).bottom, lessThanOrEqualTo(phone.height));
  });
}
