import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'ai_settings.dart';

/// Error taxonomy for one OpenAI-compatible request (TICKETS_M2A T-15):
/// 未配置 / 401 / 超时 / 网络 / 429 / 空回复.
enum AiErrorKind {
  notConfigured,
  unauthorized,
  timeout,
  network,
  rateLimited,
  emptyReply,

  /// The server answered but refused the request (400 / 404 / 422). A wrong
  /// model name or a wrong path lands here, and reporting it as "no network"
  /// sends the reader after a connection problem that does not exist.
  rejected,
}

/// Outcome of the one-shot probe.
class AiTestResult {
  const AiTestResult._(this.ok, this.latencyMs, this.error, this.detail);

  const AiTestResult.ok(int latencyMs) : this._(true, latencyMs, null, null);

  const AiTestResult.failed(AiErrorKind error, {String? detail})
    : this._(false, null, error, detail);

  final bool ok;
  final int? latencyMs;
  final AiErrorKind? error;

  /// The machine reason behind a failure, for the config page's status line.
  final String? detail;
}

/// One raw HTTP answer (status + text body).
class AiHttpResponse {
  const AiHttpResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

/// Transport seam: the real implementation talks to dart:io, tests inject a
/// fake. Failures are reported as [AiTransportFailure] so classification never
/// depends on an exception message (which could echo request material).
abstract interface class AiTransport {
  Future<AiHttpResponse> send({
    required Uri uri,
    required String apiKey,
    required String body,
    required Duration timeout,
  });
}

class AiTransportFailure implements Exception {
  const AiTransportFailure(this.kind, [this.detail]);

  final AiErrorKind kind;

  /// A short machine reason for the failure ("Socket errno 7", "HTTP 400"),
  /// never the key and never the response body. The page shows it next to the
  /// sentence so a failure can be told apart without re-running it.
  final String? detail;
}

/// OpenAI-compatible `chat/completions` transport (dart:io).
class HttpAiTransport implements AiTransport {
  const HttpAiTransport();

  @override
  Future<AiHttpResponse> send({
    required Uri uri,
    required String apiKey,
    required String body,
    required Duration timeout,
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(uri).timeout(timeout);
      request.headers.contentType = ContentType.json;
      // Two details that only bite on a real device:
      // - without a length Dart sends `Transfer-Encoding: chunked`, which
      //   gateways in front of the OpenAI-compatible endpoints reject;
      // - the default `Dart/3.x` user agent is refused by some WAF rules.
      final bytes = utf8.encode(body);
      request.contentLength = bytes.length;
      request.headers.set(
        HttpHeaders.userAgentHeader,
        'Gringotts/1.0 (+dart:io)',
      );
      // The key only ever lives in the request header; it is never written to
      // a log, a file, an error message or a returned value.
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      request.add(bytes);
      final response = await request.close().timeout(timeout);
      final text = await response
          .transform(utf8.decoder)
          .join()
          .timeout(timeout);
      return AiHttpResponse(response.statusCode, text);
    } on TimeoutException {
      throw const AiTransportFailure(AiErrorKind.timeout, 'Timeout');
    } on SocketException catch (error) {
      final code = error.osError?.errorCode;
      throw AiTransportFailure(
        AiErrorKind.network,
        code == null ? 'Socket' : 'Socket errno $code',
      );
    } on HandshakeException {
      throw const AiTransportFailure(AiErrorKind.network, 'TLS handshake');
    } on TlsException catch (error) {
      // Separate from HandshakeException: this is the one Android throws when a
      // certificate cannot be trusted (captive portal, intercepting proxy,
      // wrong device clock). It used to fall into the catch-all and lose every
      // detail.
      throw AiTransportFailure(
        AiErrorKind.network,
        'TLS: ${_short(error.message)}',
      );
    } on HttpException catch (error) {
      throw AiTransportFailure(
        AiErrorKind.network,
        'HTTP: ${_short(error.message)}',
      );
    } on IOException catch (error) {
      throw AiTransportFailure(
        AiErrorKind.network,
        'IO: ${_short(error.toString())}',
      );
    } on FormatException {
      throw const AiTransportFailure(AiErrorKind.network, 'Bad URL or body');
    } finally {
      client.close(force: true);
    }
  }

  /// First line only, and short: enough to name the failure, never enough to
  /// carry a request.
  static String _short(String text) {
    final line = text.split('\n').first.trim();
    return line.length <= 80 ? line : '${line.substring(0, 80)}…';
  }
}

/// One OpenAI-compatible client shared by the config page's probe and (later,
/// T-16) the analysis request.
class AiClient {
  AiClient({this.transport = const HttpAiTransport()});

  /// Default one-request deadline (DESIGN_AI.md section 5 item 4).
  static const Duration defaultTimeout = Duration(
    seconds: aiDefaultTimeoutSeconds,
  );

  /// Transport seam: dart:io in production, a fake in tests.
  final AiTransport transport;

  /// `baseURL` + `/chat/completions`: the OpenAI-compatible endpoint, no
  /// vendor SDK (DESIGN_AI.md section 12).
  static Uri endpointFor(String baseUrl) {
    final trimmed = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$trimmed/chat/completions');
  }

  /// One minimal probe: a single `chat/completions` call with `max_tokens: 1`
  /// and a one-word prompt - never the analysis payload - so pressing
  /// 测试连接 cannot spend the user's analysis quota.
  Future<AiTestResult> testConnection({
    required AiSettings settings,
    required String apiKey,
  }) async {
    if (apiKey.trim().isEmpty || settings.baseUrl.trim().isEmpty) {
      return const AiTestResult.failed(AiErrorKind.notConfigured);
    }
    final Duration timeout = settings.timeoutSeconds <= 0
        ? defaultTimeout
        : Duration(seconds: settings.timeoutSeconds);
    // A pasted key often carries a trailing newline; an untrimmed value makes
    // the Authorization header malformed and dies as "no network".
    final key = apiKey.trim();
    final stopwatch = Stopwatch()..start();
    try {
      final response = await transport.send(
        uri: endpointFor(settings.baseUrl),
        apiKey: key,
        body: jsonEncode(<String, dynamic>{
          'model': settings.model,
          'messages': <Map<String, String>>[
            <String, String>{'role': 'user', 'content': 'ping'},
          ],
          'max_tokens': 1,
          'temperature': 0,
          'stream': false,
        }),
        timeout: timeout,
      );
      stopwatch.stop();
      final statusError = _errorForStatus(response.statusCode);
      if (statusError != null) {
        return AiTestResult.failed(
          statusError,
          detail:
              'HTTP ${response.statusCode} · ${stopwatch.elapsedMilliseconds}ms',
        );
      }
      if (!_hasReplyContent(response.body)) {
        return const AiTestResult.failed(AiErrorKind.emptyReply);
      }
      return AiTestResult.ok(stopwatch.elapsedMilliseconds);
    } on AiTransportFailure catch (failure) {
      // The elapsed time separates a request that never left (a few
      // milliseconds) from one that died in a TLS handshake or a timeout.
      return AiTestResult.failed(
        failure.kind,
        detail:
            '${failure.detail ?? failure.kind.name} · '
            '${stopwatch.elapsedMilliseconds}ms',
      );
    } on FormatException {
      return AiTestResult.failed(
        AiErrorKind.network,
        detail: 'Bad URL or body · ${stopwatch.elapsedMilliseconds}ms',
      );
    } catch (error) {
      // Nothing raw reaches the screen, but the exception TYPE names the class
      // of failure and cannot carry request material.
      return AiTestResult.failed(
        AiErrorKind.network,
        detail: '${error.runtimeType} · ${stopwatch.elapsedMilliseconds}ms',
      );
    }
  }

  /// One analysis / chat request. Returns the assistant text.
  ///
  /// Throws [AiTransportFailure] carrying the classified kind, so the page can
  /// show the exact sentence from DESIGN_AI.md section 10 without ever reading
  /// an exception message (which could echo request material).
  Future<String> complete({
    required AiSettings settings,
    required String apiKey,
    required List<Map<String, String>> messages,
    int maxTokens = 600,
  }) async {
    if (apiKey.trim().isEmpty || settings.baseUrl.trim().isEmpty) {
      throw const AiTransportFailure(AiErrorKind.notConfigured);
    }
    final Duration timeout = settings.timeoutSeconds <= 0
        ? defaultTimeout
        : Duration(seconds: settings.timeoutSeconds);
    final key = apiKey.trim();
    try {
      final response = await transport.send(
        uri: endpointFor(settings.baseUrl),
        apiKey: key,
        body: jsonEncode(<String, dynamic>{
          'model': settings.model,
          'messages': messages,
          'max_tokens': maxTokens,
          'temperature': settings.temperature,
          'stream': false,
        }),
        timeout: timeout,
      );
      final statusError = _errorForStatus(response.statusCode);
      if (statusError != null) {
        throw AiTransportFailure(statusError, 'HTTP ${response.statusCode}');
      }
      final text = _replyText(response.body);
      if (text == null || text.trim().isEmpty) {
        throw const AiTransportFailure(AiErrorKind.emptyReply);
      }
      return text.trim();
    } on AiTransportFailure {
      rethrow;
    } on FormatException {
      throw const AiTransportFailure(AiErrorKind.network);
    } catch (_) {
      throw const AiTransportFailure(AiErrorKind.network);
    }
  }

  static AiErrorKind? _errorForStatus(int statusCode) {
    if (statusCode >= 200 && statusCode < 300) return null;
    if (statusCode == 401 || statusCode == 403) return AiErrorKind.unauthorized;
    if (statusCode == 429) return AiErrorKind.rateLimited;
    if (statusCode == 400 || statusCode == 404 || statusCode == 422) {
      return AiErrorKind.rejected;
    }
    if (statusCode >= 500) return AiErrorKind.network;
    return AiErrorKind.rejected;
  }

  /// A 2xx answer is only "usable" when it carries non-empty assistant text.
  static bool _hasReplyContent(String body) => _replyText(body) != null;

  /// `choices[0].message.content`, or null when the shape is not usable.
  static String? _replyText(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final choices = decoded['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final first = choices.first;
      if (first is! Map) return null;
      final message = first['message'];
      final content = message is Map ? message['content'] : null;
      if (content is! String || content.trim().isEmpty) return null;
      return content;
    } on FormatException {
      return null;
    }
  }
}
