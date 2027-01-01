import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/features/security/passphrase_page.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  const String why = 'This computer can’t store keys safely';

  Widget page({
    required bool firstRun,
    Future<bool> Function(String passphrase)? onSubmit,
    Future<void> Function()? onStartOver,
    Future<void> Function()? onRetryKeyring,
  }) => testApp(
    home: PassphrasePage(
      firstRun: firstRun,
      canRecover: true,
      onSubmit: onSubmit ?? (String _) async => true,
      onRecover: (String _, String _) async => true,
      onStartOver: onStartOver ?? () async {},
      onRetryKeyring: onRetryKeyring,
    ),
  );

  Future<T> fullDisk<T>() async => throw const FileSystemException('full');

  testWidgets('a password that cannot be saved in the first setup says so', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      page(firstRun: true, onSubmit: (String _) => fullDisk()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'hunter22');
    await tester.enterText(find.byType(TextField).last, 'hunter22');
    await tester.pump();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Couldn’t save.'), findsOneWidget);
  });

  testWidgets('a failed start does not show at the recovery key', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      page(firstRun: false, onSubmit: (String _) => fullDisk()),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'hunter22');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Couldn’t load'), findsOneWidget);

    await tester.tap(find.text('Forgot the password?'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Couldn’t'), findsNothing);
  });

  testWidgets('typing after a wrong password replaces it', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      page(firstRun: false, onSubmit: (String _) async => false),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'hunter23');

    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final EditableText field = tester.widget(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
    expect(
      field.controller.selection,
      const TextSelection(baseOffset: 0, extentOffset: 8),
    );
  });

  testWidgets('a keyring that fails again can be tried once more', (
    WidgetTester tester,
  ) async {
    int tries = 0;
    await tester.pumpWidget(
      page(
        firstRun: false,
        onRetryKeyring: () {
          tries++;
          return fullDisk();
        },
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();

    expect(tries, 2);
  });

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
