import 'package:http/http.dart' as http;

/// Adds the user's YouTube sign-in to requests for youtube.com, and only
/// those: audio hosts and anything else never see the cookies.
class AuthenticatedClient extends http.BaseClient {
  final http.Client _inner;
  final String? _cookieHeader;

  AuthenticatedClient({http.Client? inner, String? cookieHeader})
      : _cookieHeader = cookieHeader,
        _inner = inner ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final cookies = _cookieHeader;
    final host = request.url.host;
    if (cookies != null &&
        cookies.isNotEmpty &&
        (host == 'youtube.com' || host.endsWith('.youtube.com'))) {
      request.headers['Cookie'] = cookies;
    }
    return _inner.send(request);
  }

  @override
  void close() => _inner.close();
}
