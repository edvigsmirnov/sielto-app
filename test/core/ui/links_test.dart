import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sielto/core/ui/links.dart';

import '../../support/test_app.dart';

void main() {
  setUpAll(initializeTestApp);

  const String url = 'https://example.com/';
  const MethodChannel browser = MethodChannel(
    'plugins.flutter.io/url_launcher',
  );

  for (final (String system, bool Function() open, String? copied)
      in <(String, bool Function(), String?)>[
        ('that opens it', () => true, null),
        ('without a browser', () => false, url),
        ('that fails', () => throw PlatformException(code: 'failed'), url),
      ]) {
    testWidgets('a link on a system $system copies $copied', (
      WidgetTester tester,
    ) async {
      String? clipboard;
      void answer(
        MethodChannel channel,
        Future<Object?> Function(MethodCall call)? handler,
      ) => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        handler,
      );
      answer(browser, (_) async => open());
      addTearDown(() => answer(browser, null));
      answer(SystemChannels.platform, (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard =
              (call.arguments as Map<Object?, Object?>)['text'] as String?;
        }
        return null;
      });
      addTearDown(() => answer(SystemChannels.platform, null));
      await tester.pumpWidget(
        testApp(
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => TextButton(
                onPressed: () => openLink(context, url),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(clipboard, copied);
      expect(find.byType(SnackBar), copied == null ? findsNothing : findsOne);
    });
  }
}
