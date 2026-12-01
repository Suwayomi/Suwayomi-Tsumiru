import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../features/onboarding/data/server_resolver.dart' show kAuthProbeQuery;
import '../crash/diagnostics.dart';
import 'cookie_headers.dart';

import 'fast_connect_client_stub.dart'
    if (dart.library.io) 'fast_connect_client_io.dart';

/// Connection establishment limit; slow responses still get the full request timeout.
const kConnectionEstablishTimeout = Duration(seconds: 8);

class TimeoutHttpClient extends http.BaseClient {
  TimeoutHttpClient(
    this.timeout, {
    this.retries = 0,
    this.retryDelay = const Duration(seconds: 1),
    this.onConnectionFailure,
    this.isCurrentSession,
    this.retryHeaders,
    this.resolveUrl,
    http.Client? inner,
  }) : _inner = inner ?? createFastConnectClient(kConnectionEstablishTimeout);

  final Duration timeout;
  final int retries;
  final Duration retryDelay;

  /// Retry the returned endpoint once, even with retries disabled; return null for unsafe replays.
  final Future<Uri?> Function(http.BaseRequest request)? onConnectionFailure;

  final bool Function()? isCurrentSession;

  /// Refresh retry headers below the auth link; throwing abandons the retry with the original failure.
  final Future<Map<String, String>> Function(Map<String, String> headers)?
  retryHeaders;

  /// The address each request is first sent to, read when it is sent rather
  /// than when the client was built; null keeps the request's own URL.
  final Future<Uri?> Function(http.BaseRequest request)? resolveUrl;

  final http.Client _inner;

  void _checkSession() {
    if (isCurrentSession?.call() == false) {
      throw StateError('Authentication session changed');
    }
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest original) async {
    final request = await _atResolvedUrl(original);
    if (request is http.MultipartRequest &&
        request.url.path.endsWith('/api/graphql') &&
        (request.headers['authorization']?.startsWith('Basic ') ?? false)) {
      final probe = http.Request('POST', request.url)
        ..followRedirects = false
        ..headers.addAll({
          for (final entry in request.headers.entries)
            if (!['cookie', 'content-type', 'content-length']
                .contains(entry.key.toLowerCase()))
              entry.key: entry.value,
        })
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({'query': kAuthProbeQuery});
      _checkSession();
      final response = await _inner.send(probe).timeout(timeout);
      await response.stream.drain<void>().timeout(timeout);
      _checkSession();
      if (response.statusCode != 200) {
        throw http.ClientException('Upload authentication probe failed');
      }
      final cookies = cookieHeaderFromSetCookie(
        response.headers['set-cookie'] ?? '',
      );
      if (cookies.split('; ').any(
        (cookie) => cookie.startsWith('suwayomi-basic-csrf='),
      )) {
        request.headers['Cookie'] = cookies;
      }
    }
    int attempt = 0;
    http.BaseRequest current = request;
    var failoverTried = false;
    // A timed-out GraphQL mutation may already be applied; never replay it.
    final isMutation = _isMutationRequest(request);

    Future<http.BaseRequest?> retryAfterFailure(Object error) async {
      _checkSession();
      if (isMutation) return null;

      // The failover is asked once per request. Another address gets one
      // replay of its own, outside the retry budget; the same address is an
      // ordinary retry. Every later failure counts against [retries], so a
      // request that failed over still gives up when the network is gone.
      Uri? replacement;
      if (!failoverTried && onConnectionFailure != null) {
        failoverTried = true;
        _checkSession();
        final selected = await onConnectionFailure!(current);
        _checkSession();
        if (selected != null && selected != current.url) replacement = selected;
      }

      if (replacement == null && attempt >= retries) return null;
      // Streamed/multipart bodies are single-use and can't be safely retried.
      final retryClone = _cloneRequest(current, url: replacement);
      if (retryClone == null) return null;
      if (replacement == null) attempt++;
      recordDiagnostic(
        '[${DateTime.now().toIso8601String()}] http-retry: '
        'attempt=$attempt failover=${replacement != null} '
        'cause=${error.runtimeType}\n',
      );
      if (replacement == null) await Future.delayed(retryDelay);
      if (retryHeaders != null) {
        try {
          final headers = await retryHeaders!(Map.of(retryClone.headers));
          retryClone.headers
            ..clear()
            ..addAll(headers);
        } catch (_) {
          return null;
        }
        _checkSession();
      }
      return retryClone;
    }

    while (true) {
      try {
        _checkSession();
        return await _inner.send(current).timeout(timeout);
      } on TimeoutException catch (e) {
        final retry = await retryAfterFailure(e);
        if (retry == null) rethrow;
        current = retry;
      } on http.ClientException catch (e) {
        final retry = await retryAfterFailure(e);
        if (retry == null) rethrow;
        current = retry;
      }
    }
  }

  /// Only a parseable GraphQL mutation is unsafe; other request bodies are treated as retryable.
  bool _isMutationRequest(http.BaseRequest request) {
    if (request is! http.Request) return false;
    try {
      final decoded = jsonDecode(request.body);
      if (decoded is! Map) return false;
      final query = decoded['query'];
      if (query is! String) return false;
      return query.trimLeft().startsWith('mutation');
    } catch (_) {
      return false;
    }
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }

  /// Moves a not-yet-sent request to the resolved address; uploads keep
  /// their unread file streams, which only become single-use once sent.
  Future<http.BaseRequest> _atResolvedUrl(http.BaseRequest original) async {
    final url = await resolveUrl?.call(original);
    if (url == null || url == original.url) return original;
    if (original is http.MultipartRequest) {
      return http.MultipartRequest(original.method, url)
        ..headers.addAll(original.headers)
        ..fields.addAll(original.fields)
        ..files.addAll(original.files)
        ..followRedirects = original.followRedirects
        ..persistentConnection = original.persistentConnection;
    }
    return _cloneRequest(original, url: url) ?? original;
  }

  http.BaseRequest? _cloneRequest(http.BaseRequest original, {Uri? url}) {
    if (original is http.Request) {
      final clone = http.Request(original.method, url ?? original.url)
        ..headers.addAll(original.headers)
        ..followRedirects = original.followRedirects
        ..persistentConnection = original.persistentConnection;

      if (original.bodyBytes.isNotEmpty) {
        clone.bodyBytes = original.bodyBytes;
      }
      return clone;
    }
    return null;
  }
}
