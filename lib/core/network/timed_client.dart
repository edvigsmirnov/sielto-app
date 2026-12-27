import 'dart:async';

import 'package:http/http.dart' as http;

/// An HTTP client for everything the app asks of a server. Without the limit a
/// request whose answer stops coming never ends, and what waits for it never
/// goes on.
class TimedClient extends http.BaseClient {
  TimedClient() : _inner = http.Client();

  /// For the answer to begin, and between two parts of it.
  static const Duration limit = Duration(seconds: 60);

  /// An upload slower than this counts as a dead connection.
  static const int slowestBytesPerSecond = 1024;

  final http.Client _inner;

  /// For the answer to a request with a body of [bytes] to begin.
  static Duration limitFor(int bytes) =>
      limit + Duration(seconds: bytes ~/ slowestBytesPerSecond);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final Completer<void> abort = Completer<void>();
    final http.StreamedResponse r = await _inner
        .send(_AbortableRequest(request, abort.future))
        .timeout(
          limitFor(request.contentLength ?? 0),
          onTimeout: () {
            // Without it the upload goes on beside the next try.
            abort.complete();
            throw TimeoutException('No answer from ${request.url.host}');
          },
        );
    return http.StreamedResponse(
      r.stream.timeout(limit),
      r.statusCode,
      contentLength: r.contentLength,
      request: request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      persistentConnection: r.persistentConnection,
      reasonPhrase: r.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}

/// The same request, which can be stopped while it is sent.
class _AbortableRequest extends http.BaseRequest with http.Abortable {
  _AbortableRequest(this._request, this.abortTrigger)
    : super(_request.method, _request.url) {
    contentLength = _request.contentLength;
    followRedirects = _request.followRedirects;
    maxRedirects = _request.maxRedirects;
    persistentConnection = _request.persistentConnection;
    headers.addAll(_request.headers);
  }

  final http.BaseRequest _request;

  @override
  final Future<void>? abortTrigger;

  @override
  http.ByteStream finalize() {
    super.finalize();
    return _request.finalize();
  }
}
