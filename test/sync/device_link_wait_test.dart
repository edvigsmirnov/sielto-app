import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sielto/core/sync/device_link.dart';
import 'package:supabase/supabase.dart';

/// Waiting for the other device, against a server that is not there.
void main() {
  /// Answers the first request with [first], later ones with a refusal by the
  /// owner.
  SupabaseClient client(FutureOr<http.Response> Function(http.Request) first) {
    bool answered = false;
    return SupabaseClient(
      'http://localhost',
      'key',
      httpClient: MockClient((http.Request request) async {
        if (!answered) {
          answered = true;
          return first(request);
        }
        return http.Response(
          jsonEncode(<Object>[
            <String, String>{'status': 'refused'},
          ]),
          200,
          headers: <String, String>{'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  }

  Future<LinkAnswer?> wait(SupabaseClient client) async =>
      DeviceLink.awaitAnswer(
        client,
        await DeviceLink.newKeyPair(),
        every: Duration.zero,
      );

  for (final (String name, Object trouble) in <(String, Object)>[
    ('a dropped request', http.ClientException('dropped')),
    ('a request without an answer', TimeoutException('60 s')),
    ('a server fault', 503),
  ]) {
    test('goes on after $name', () async {
      final SupabaseClient troubled = client(
        (http.Request request) => trouble is int
            ? http.Response('', trouble, request: request)
            : throw trouble,
      );

      expect((await wait(troubled))?.allowed, isFalse);
    });
  }

  test('ends when the server refuses the request', () async {
    final SupabaseClient refusing = client(
      (http.Request request) => http.Response(
        jsonEncode(<String, String>{'code': '42501', 'message': 'denied'}),
        403,
        request: request,
      ),
    );

    await expectLater(wait(refusing), throwsA(isA<PostgrestException>()));
  });
}
