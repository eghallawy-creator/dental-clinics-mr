import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class DentalApi {
  final String baseUrl;
  String? accessToken;
  void Function()? onUnauthorized;
  DentalApi(this.baseUrl);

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
      if (response.statusCode >= 400) {
        throw Exception('HTTP ' + response.statusCode.toString() + ': ' + raw);
      }
      return raw.isEmpty ? null : jsonDecode(raw);
    } finally {
      client.close(force: true);
    }
  }

  Future<Uint8List> downloadBytes(String path) async {
    final token = accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('انتهت جلسة الدخول؛ سجّل الدخول ثم أعد المحاولة.');
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.openUrl('GET', Uri.parse(baseUrl).resolve(path));
      request.headers.set('Accept', 'application/octet-stream');
      request.headers.set('Authorization', 'Bearer $token');
      final response = await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode == 401) {
        accessToken = null;
        onUnauthorized?.call();
      }
      if (response.statusCode >= 400) {
        await response.drain<void>();
        throw HttpException('تعذر تنزيل الملف الطبي (HTTP ${response.statusCode}).');
      }
      final output = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in response.timeout(const Duration(seconds: 30))) {
        total += chunk.length;
        if (total > 64 * 1024 * 1024) {
          throw StateError('تجاوز الملف حد التنزيل المسموح.');
        }
        output.add(chunk);
      }
      return output.takeBytes();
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
