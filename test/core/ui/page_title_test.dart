import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/detail_host.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  testWidgets('a title too long for a phone gets smaller and stays whole', (
    WidgetTester tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 640)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const String title = 'Политика конфиденциальности';
    await tester.pumpWidget(
      testApp(
        home: Builder(
          builder: (BuildContext context) =>
              Scaffold(appBar: sageAppBar(context, title: const Text(title))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final RenderParagraph paragraph = tester.renderObject(find.text(title));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(
      paragraph.size.width,
      paragraph.getMaxIntrinsicWidth(double.infinity),
    );
    final Rect shown = tester.getRect(find.text(title));
    expect(shown.left, greaterThanOrEqualTo(0));
    expect(shown.right, lessThanOrEqualTo(360));
  });
}
