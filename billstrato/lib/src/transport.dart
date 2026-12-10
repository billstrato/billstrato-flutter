import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'errors.dart';

const defaultBaseUrl = 'https://api.billstrato.com/api/v1';
const sdkVersion = '0.1.3';

/// Settings shared by the app client and the server client.
class BillstratoOptions {
  /// Defaults to https://api.billstrato.com/api/v1.
  final String baseUrl;

  /// Per attempt.
  final Duration timeout;

  /// Retries after the first attempt for calls that are safe to repeat.
  final int maxRetries;

  /// Your own client, e.g. for proxies or tests.
  final http.Client? httpClient;

  const BillstratoOptions({this.baseUrl = defaultBaseUrl, this.timeout = const Duration(seconds: 30), this.maxRetries = 2, this.httpClient});
}

final _random = Random.secure();

/// A random v4 UUID for idempotency keys.
String randomId() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Exponential backoff with jitter: 0.5 s, 1 s, 2 s ... capped at 8 s.
Duration backoff(int attempt) {
  final cap = min(8000, 500 * pow(2, attempt).toInt());
  return Duration(milliseconds: cap ~/ 2 + _random.nextInt(cap ~/ 2 + 1));
}

/// JSON in, `result` out, typed errors, retries.
class Transport {
  final BillstratoOptions options;
  final Future<Map<String, String>> Function() headers;
  final http.Client _http;
  final String? userAgent;

  Transport(this.options, this.headers, {this.userAgent}) : _http = options.httpClient ?? http.Client();

  Uri uri(String path, [Map<String, Object?>? query]) {
    final base = options.baseUrl.replaceAll(RegExp(r'/+$'), '');
    final q = <String, String>{
      for (final e in (query ?? const <String, Object?>{}).entries)
        if (e.value != null) e.key: '${e.value}',
    };
    final u = Uri.parse('$base$path');
    return q.isEmpty ? u : u.replace(queryParameters: q);
  }

  /// [retrySafe]: repeating cannot do harm. [idempotent]: the route deduplicates by Idempotency-Key.
  Future<T> request<T>(String method, String path, {Map<String, Object?>? query, Map<String, Object?>? body, bool retrySafe = false, bool idempotent = false, String? idempotencyKey}) async {
    final idem = (idempotent || idempotencyKey != null) ? (idempotencyKey ?? randomId()) : null;
    final safe = method == 'GET' || retrySafe || idem != null;
    final payload = body == null
        ? null
        : jsonEncode({
            for (final e in body.entries)
              if (e.value != null) e.key: e.value
          });
    for (var attempt = 0;; attempt++) {
      http.Response res;
      try {
        final h = <String, String>{'Accept': 'application/json', ...await headers()};
        if (userAgent != null) h['User-Agent'] = userAgent!;
        if (payload != null) h['Content-Type'] = 'application/json';
        if (idem != null) h['Idempotency-Key'] = idem;
        final req = http.Request(method, uri(path, query))..headers.addAll(h);
        if (payload != null) req.body = payload;
        res = await http.Response.fromStream(await _http.send(req).timeout(options.timeout)).timeout(options.timeout);
      } on TimeoutException {
        if (safe && attempt < options.maxRetries) {
          await Future<void>.delayed(backoff(attempt));
          continue;
        }
        throw BillstratoException('Billstrato did not answer in time', status: 0, code: 'timeout');
      } on Exception catch (e) {
        if (e is BillstratoException) rethrow;
        if (safe && attempt < options.maxRetries) {
          await Future<void>.delayed(backoff(attempt));
          continue;
        }
        throw BillstratoException('Could not reach Billstrato: $e', status: 0, code: 'connection_error');
      }
      Object? decoded;
      if (res.body.isNotEmpty) {
        try {
          decoded = jsonDecode(utf8.decode(res.bodyBytes));
        } on FormatException {
          decoded = {'error': res.body.length > 300 ? res.body.substring(0, 300) : res.body};
        }
      }
      if (res.statusCode >= 200 && res.statusCode < 300) {
        // Most routes wrap the answer in {result}; list routes answer with the list itself.
        if (decoded is Map && decoded.containsKey('result')) return decoded['result'] as T;
        return decoded as T;
      }
      final wait = double.tryParse(res.headers['retry-after'] ?? '');
      final err = BillstratoException.fromResponse(res.statusCode, decoded, requestId: res.headers['x-request-id'], retryAfter: wait);
      final again = res.statusCode == 429 || res.statusCode == 503 || (safe && (res.statusCode == 500 || res.statusCode == 502 || res.statusCode == 504));
      if (again && attempt < options.maxRetries) {
        await Future<void>.delayed(wait != null ? Duration(milliseconds: (min(wait, 60) * 1000).round()) : backoff(attempt));
        continue;
      }
      throw err;
    }
  }

  void close() => _http.close();
}
