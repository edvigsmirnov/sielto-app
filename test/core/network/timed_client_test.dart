import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/core/network/timed_client.dart';

/// Widget tests, since their clock moves only with [WidgetTester.pump].
void main() {
  /// Posts [bytes] to a server that answers after [answerAfter].
  ({Future<Object> outcome, List<String> stopped}) post(
    int bytes, {
    required Duration answerAfter,
  }) {
    final List<String> stopped = <String>[];
    final TimedClient client = http.runWithClient(
      TimedClient.new,
      () => MockClient.streaming((http.BaseRequest request, _) async {
        if (request case http.Abortable(:final Future<void> abortTrigger?)) {
          unawaited(abortTrigger.then((_) => stopped.add(request.method)));
        }
        await Future<void>.delayed(answerAfter);
        return http.StreamedResponse(const Stream<List<int>>.empty(), 200);
      }),
    );
    final Future<Object> outcome = client
        .post(Uri.parse('https://example.com'), body: Uint8List(bytes))
        .then<Object>(
          (http.Response r) => r.statusCode,
          onError: (Object e) => e.runtimeType,
        );
    return (outcome: outcome, stopped: stopped);
  }

  testWidgets('a large upload over a slow connection gets through', (
    WidgetTester tester,
  ) async {
    const Duration answerAfter = Duration(seconds: 90);
    final ({Future<Object> outcome, List<String> stopped}) sent = post(
      200 * 1024,
      answerAfter: answerAfter,
    );

    await tester.pump(answerAfter);

    expect(await sent.outcome, 200);
    expect(sent.stopped, isEmpty);
  });

  testWidgets(
    'a request without an answer ends after the limit and is stopped',
    (WidgetTester tester) async {
      const Duration never = Duration(hours: 1);
      final ({Future<Object> outcome, List<String> stopped}) sent = post(
        0,
        answerAfter: never,
      );

      await tester.pump(TimedClient.limit);

      expect(await sent.outcome, TimeoutException);
      expect(sent.stopped, <String>['POST']);
      await tester.pump(never);
    },
  );
}
