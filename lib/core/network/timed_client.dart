import 'package:http/http.dart' as http;

/// An HTTP client for everything the app asks of a server. Without the limit a
/// request whose answer stops coming never ends, and what waits for it never
/// goes on.
class TimedClient extends http.BaseClient {
  TimedClient() : _inner = http.Client();

  /// For the answer to begin, and between two parts of it.
  static const Duration limit = Duration(seconds: 60);

  final http.Client _inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final http.StreamedResponse r = await _inner.send(request).timeout(limit);
    return http.StreamedResponse(
      r.stream.timeout(limit),
      r.statusCode,
      contentLength: r.contentLength,
      request: r.request,
      headers: r.headers,
      isRedirect: r.isRedirect,
      persistentConnection: r.persistentConnection,
      reasonPhrase: r.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
