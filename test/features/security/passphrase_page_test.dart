import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sielto/features/security/passphrase_page.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  const String why = 'This computer can’t store keys safely';

  Widget page({required bool firstRun}) => testApp(
    home: PassphrasePage(
      firstRun: firstRun,
      canRecover: true,
      onSubmit: (String _) async => true,
      onRecover: (String _, String _) async => true,
      onStartOver: () async {},
    ),
  );

  testWidgets('setting the password explains why the app asks for it', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(page(firstRun: true));
    await tester.pumpAndSettle();

    expect(find.textContaining(why), findsOneWidget);
  });

  testWidgets('entering the password at a start shows no explanation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(page(firstRun: false));
    await tester.pumpAndSettle();

    expect(find.text('Enter your password'), findsOneWidget);
    expect(find.textContaining(why), findsNothing);
  });

  testWidgets('resetting the password shows no explanation', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(page(firstRun: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Forgot the password?'));
    await tester.pumpAndSettle();

    expect(find.text('Reset the password'), findsOneWidget);
    expect(find.textContaining(why), findsNothing);
  });
}
