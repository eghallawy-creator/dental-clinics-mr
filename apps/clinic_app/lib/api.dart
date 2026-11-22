import 'dart:convert';
import 'dart:io';
import 'dart:math';

class DentalApiException implements Exception {
  const DentalApiException(this.statusCode, this.body);

  final int statusCode;
  final dynamic body;

  @override
  String toString() => 'HTTP $statusCode: $body';
}

class DentalApi {
  final String baseUrl;
  String? accessToken;
  void Function()? onUnauthorized;
  DentalApi(String baseUrl) : baseUrl = _validateBaseUrl(baseUrl);

  static String _validateBaseUrl(String value) {
    final normalized = value.trim().replaceFirst(RegExp(r'/+(String method, String path, [Map<String, dynamic>? input]) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl(method, Uri.parse(baseUrl + path));
      request.followRedirects = false;
      request.headers.set('Accept', 'application/json');
      if (accessToken != null) request.headers.set('Authorization', 'Bearer ' + accessToken!);
      if (input != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(input));
      }
      final response = await request.close().timeout(const Duration(seconds: 15));
      final raw = await utf8.decoder.bind(response).join();
      if (response.statusCode == 401 && accessToken != null) {
        accessToken = null;
        onUnauthorized?.call();
      }
      final dynamic decoded = raw.isEmpty
          ? null
          : (() {
              try {
                return jsonDecode(raw);
              } on FormatException {
                return raw;
              }
            })();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw DentalApiException(response.statusCode, decoded);
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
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
  return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' +
      hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' + hex.substring(20);
}

bool validFdiTooth(int number) {
  final q = number ~/ 10;
  final t = number % 10;
  return (q >= 1 && q <= 4 && t >= 1 && t <= 8) ||
      (q >= 5 && q <= 8 && t >= 1 && t <= 5);
}
), '');
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.query.isNotEmpty || uri.fragment.isNotEmpty) {
      throw ArgumentError.value(value, 'baseUrl', 'A valid API origin is required.');
    }
    final host = uri.host.toLowerCase();
    final loopback = host == 'localhost' || host == '127.0.0.1' || host == '::1';
    if (uri.scheme != 'https' && !(uri.scheme == 'http' && loopback)) {
      throw ArgumentError.value(
        value,
        'baseUrl',
        'HTTPS is required except for localhost loopback development URLs.',
      );
    }
    return normalized;
  }

  Future<dynamic> call(String method, String path, [Map<String, dynamic>? input]) async {
    final client = HttpClient();
    client.connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl(method, Uri.parse(baseUrl + path));
      request.headers.set('Accept', 'application/json');
      if (accessToken != null) request.headers.set('Authorization', 'Bearer ' + accessToken!);
      if (input != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(input));
      }
      final response = await request.close().timeout(const Duration(seconds: 15));
      final raw = await utf8.decoder.bind(response).join();
      if (response.statusCode == 401 && accessToken != null) {
        accessToken = null;
        onUnauthorized?.call();
      }
      final dynamic decoded = raw.isEmpty
          ? null
          : (() {
              try {
                return jsonDecode(raw);
              } on FormatException {
                return raw;
              }
            })();
      if (response.statusCode >= 400) {
        throw DentalApiException(response.statusCode, decoded);
      }
      return decoded;
    } finally {
      client.close(force: true);
    }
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
  return hex.substring(0, 8) + '-' + hex.substring(8, 12) + '-' +
      hex.substring(12, 16) + '-' + hex.substring(16, 20) + '-' + hex.substring(20);
}

bool validFdiTooth(int number) {
  final q = number ~/ 10;
  final t = number % 10;
  return (q >= 1 && q <= 4 && t >= 1 && t <= 8) ||
      (q >= 5 && q <= 8 && t >= 1 && t <= 5);
}
