import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'api_origin.dart';

class DentalApiException implements Exception {
  const DentalApiException(this.statusCode, this.body);
  final int statusCode;
  final dynamic body;

  // Do not expose server response bodies (which may contain clinical data) in UI/logs.
  @override
  String toString() => 'HTTP $statusCode';
}

class DentalApi {
  final String baseUrl;
  String? accessToken;
  void Function()? onUnauthorized;
  void Function()? onAccessRevoked;
  DentalApi(String baseUrl) : baseUrl = normalizeApiBaseUrl(baseUrl);

  Future<dynamic> call(
    String method,
    String path, [
    Map<String, dynamic>? input,
  ]) async {
    final relative = Uri.tryParse(path);
    if (relative == null ||
        !path.startsWith('/') ||
        path.startsWith('//') ||
        relative.hasAuthority ||
        relative.hasScheme ||
        relative.hasFragment) {
      throw ArgumentError('An API-relative path is required.');
    }
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl(method, Uri.parse(baseUrl + path));
      request.followRedirects = false;
      request.headers.set('Accept', 'application/json');
      if (accessToken != null)
        request.headers.set('Authorization', 'Bearer ' + accessToken!);
      if (input != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(input));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      final raw = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 401 && accessToken != null) {
        accessToken = null;
        onUnauthorized?.call();
      }
      if (response.statusCode >= 300) {
        dynamic body;
        try {
          body = raw.isEmpty ? null : jsonDecode(raw);
        } on FormatException {
          body = null;
        }
        throw DentalApiException(response.statusCode, body);
      }
      return raw.isEmpty ? null : jsonDecode(raw);
    } finally {
      client.close(force: true);
    }
  }

  /// Retries only transient/ambiguous failures for operations protected by a
  /// server-side idempotency UUID. The exact same payload and operationId are
  /// reused on every attempt; validation and payload-mismatch errors are never retried.
  Future<dynamic> callIdempotent(
    String method,
    String path,
    Map<String, dynamic> input, {
    int maxAttempts = 3,
  }) async {
    if (maxAttempts < 1 || maxAttempts > 5) {
      throw ArgumentError.value(maxAttempts, 'maxAttempts', 'Must be 1..5');
    }

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      try {
        return await call(method, path, input);
      } on DentalApiException catch (error) {
        final body = error.body;
        final retryableConflict = error.statusCode == 409 &&
            body is Map &&
            body['error'] == 'concurrent_transaction_retry';
        final retryableStatus = const {408, 425, 429, 500, 502, 503, 504}
            .contains(error.statusCode);
        if ((!retryableConflict && !retryableStatus) ||
            attempt + 1 == maxAttempts) {
          rethrow;
        }
      } on SocketException {
        if (attempt + 1 == maxAttempts) rethrow;
      } on TimeoutException {
        if (attempt + 1 == maxAttempts) rethrow;
      } on HttpException {
        if (attempt + 1 == maxAttempts) rethrow;
      }

      await Future<void>.delayed(
        Duration(milliseconds: 250 * (1 << attempt)),
      );
    }

    throw StateError('Idempotent request exhausted its retry budget.');
  }

  Future<List<Map<String, dynamic>>> list(String path) async {
    final raw = (await call('GET', path)) as List<dynamic>;
    return raw.map((item) => Map<String, dynamic>.from(item as Map)).toList();
  }
}

String newOperationId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return hex.substring(0, 8) +
      '-' +
      hex.substring(8, 12) +
      '-' +
      hex.substring(12, 16) +
      '-' +
      hex.substring(16, 20) +
      '-' +
      hex.substring(20);
}

bool validFdiTooth(int number) {
  final q = number ~/ 10;
  final t = number % 10;
  return (q >= 1 && q <= 4 && t >= 1 && t <= 8) ||
      (q >= 5 && q <= 8 && t >= 1 && t <= 5);
}
