import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'api.dart';
import 'session_store.dart';

/// Resumable tus 1.0 uploader for private patient medical files.
/// Only upload metadata is persisted in OS secure storage; file bytes are never
/// copied into preferences or secure storage. After an interruption, the user
/// selects the same source file again and the client resumes from HEAD offset.
class MedicalTusClient {
  MedicalTusClient(
    this.api, {
    SecureKeyValueStore? storage,
  }) : _storage = storage ?? const FlutterSecureKeyValueStore();

  final DentalApi api;
  final SecureKeyValueStore _storage;

  static const int maxFileBytes = 64 * 1024 * 1024;
  static const int chunkBytes = 1024 * 1024;
  static const int _maxChunkRetries = 4;

  static String rejectionMessageForErrorCode(String? errorCode) {
    if (errorCode == 'medical_upload_sha256_mismatch') {
      return 'بصمة SHA-256 للملف المرفوع لا تطابق الملف الأصلي؛ أعد اختيار الملف الصحيح.';
    }
    if (errorCode == 'medical_file_rejected_by_antivirus') {
      return 'رفض فحص مضاد الفيروسات الملف الطبي.';
    }
    return 'رفض الخادم الملف الطبي أثناء التحقق.';
  }

  static const Map<String, String> _mimeTypes = {
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'pdf': 'application/pdf',
    'dcm': 'application/dicom',
    'dicom': 'application/dicom',
  };

  static String? contentTypeForFileName(String fileName) {
    final clean = fileName.replaceAll(String.fromCharCode(92), '/').split('/').last;
    final dot = clean.lastIndexOf('.');
    if (dot < 0 || dot == clean.length - 1) return null;
    return _mimeTypes[clean.substring(dot + 1).toLowerCase()];
  }

  /// Parses the mandatory authoritative Upload-Offset from a successful TUS PATCH.
  /// A missing, malformed or unexpected value must never be inferred as success.
  static int requirePatchOffset(Map<String, String> headers, int expectedOffset) {
    final rawReported = headers['upload-offset'];
    final reported = rawReported == null ? null : int.tryParse(rawReported);
    if (reported == null || reported != expectedOffset) {
      throw StateError('الخادم لم يُرجع موضع الجزء الصحيح؛ أعد استعلام حالة الرفع قبل المتابعة.');
    }
    return reported;
  }

  Future<Map<String, dynamic>> uploadFile({
    required File file,
    required String patientId,
    required String fileName,
    required String contentType,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final token = api.accessToken;
    if (token == null || token.isEmpty) {
      throw StateError('انتهت جلسة الدخول؛ سجّل الدخول ثم أعد المحاولة.');
    }

    final size = await file.length();
    if (size < 1 || size > maxFileBytes) {
      throw ArgumentError('حجم الملف يجب أن يكون بين 1 بايت و64 ميغابايت.');
    }

    final normalizedName = _safeFileName(fileName);
    final normalizedType = contentType.trim().toLowerCase();
    if (normalizedName == null || !_mimeTypes.values.contains(normalizedType)) {
      throw ArgumentError('نوع الملف أو اسمه غير مدعوم.');
    }

    final claims = _jwtClaims(token);
    final clinicId = claims['clinic_id']?.toString() ?? '';
    final actorId = claims['sub']?.toString() ?? '';
    if (!_isGuid(clinicId) || !_isGuid(actorId) || !_isGuid(patientId)) {
      throw StateError('تعذر التحقق من هوية العيادة أو المريض أو المستخدم.');
    }

    final sha256Hex = await _sha256File(file);
    final stateKey = 'dental.medical.tus.v1.$patientId.$sha256Hex';
    final baseUri = Uri.parse(api.baseUrl);
    final createUri = baseUri.resolve('/api/v1/patients/$patientId/medical-file-uploads');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);

    try {
      _UploadState? state = await _readState(stateKey);
      if (state != null &&
          (state.patientId != patientId ||
              state.clinicId != clinicId ||
              state.actorId != actorId ||
              state.fileName != normalizedName ||
              state.contentType != normalizedType ||
              state.size != size ||
              state.sha256 != sha256Hex ||
              !_sameOrigin(_safeUri(state.uploadUrl, baseUri), baseUri))) {
        await _storage.delete(stateKey);
        state = null;
      }

      var offset = 0;
      if (state != null) {
        final uploadUri = _safeUri(state.uploadUrl, baseUri);
        final head = await _head(client, uploadUri, token);
        if (head.statusCode == 200) {
          offset = _readOffset(head, size);
        } else if (head.statusCode == 404 || head.statusCode == 410) {
          // The final response may have been lost after the server committed and
          // deleted staging. Finalize is idempotent by tus ID + operation ID.
          Map<String, dynamic>? alreadyFinalized;
          try {
            alreadyFinalized = await _tryFinalize(client, uploadUri, state, token);
          } on MedicalFileRejectedException {
            await _storage.delete(stateKey);
            rethrow;
          }
          if (alreadyFinalized != null) {
            await _storage.delete(stateKey);
            onProgress?.call(size, size);
            return alreadyFinalized;
          }
          await _storage.delete(stateKey);
          state = null;
        } else {
          _throwHttpFailure(head.statusCode, 'تعذر استعادة جلسة الرفع.');
        }
      }

      if (state == null) {
        final operationId = newOperationId();
        final metadata = <String, String>{
          'clinicId': clinicId,
          'patientId': patientId,
          'actorId': actorId,
          'operationId': operationId,
          'filename': normalizedName,
          'contentType': normalizedType,
          'sha256': sha256Hex,
        };
        final response = await _send(
          client,
          'POST',
          createUri,
          token,
          headers: {
            'Tus-Resumable': '1.0.0',
            'Upload-Length': size.toString(),
            'Upload-Metadata': _encodeMetadata(metadata),
          },
          emptyPost: true,
        );
        if (response.statusCode != 201) {
          _throwHttpFailure(response.statusCode, 'تعذر بدء الرفع المتقطع.');
        }

        final location = response.headers['location'];
        if (location == null || location.isEmpty) {
          throw StateError('الخادم لم يُرجع عنوان جلسة الرفع.');
        }
        final uploadUri = _safeUri(location, baseUri);
        state = _UploadState(
          uploadUrl: uploadUri.toString(),
          operationId: operationId,
          clinicId: clinicId,
          actorId: actorId,
          patientId: patientId,
          fileName: normalizedName,
          contentType: normalizedType,
          size: size,
          sha256: sha256Hex,
        );
        await _writeState(stateKey, state);
        offset = 0;
      }

      final uploadUri = _safeUri(state.uploadUrl, baseUri);
      onProgress?.call(offset, size);
      final source = await file.open(mode: FileMode.read);
      try {
        while (offset < size) {
          await source.setPosition(offset);
          final wanted = (size - offset) < chunkBytes ? size - offset : chunkBytes;
          final chunk = await source.read(wanted);
          if (chunk.isEmpty) {
            throw StateError('انتهى الملف قبل اكتمال الرفع.');
          }

          final chunkStart = offset;
          final expectedOffset = offset + chunk.length;
          final checksum = base64.encode(sha1.convert(chunk).bytes);
          var attempts = 0;
          var chunkComplete = false;

          while (!chunkComplete) {
            var retryCounted = false;
            try {
              final response = await _send(
                client,
                'PATCH',
                uploadUri,
                token,
                headers: {
                  'Tus-Resumable': '1.0.0',
                  'Upload-Offset': offset.toString(),
                  'Upload-Checksum': 'sha1 $checksum',
                  HttpHeaders.contentTypeHeader: 'application/offset+octet-stream',
                },
                body: chunk,
              );

              if (response.statusCode == 204) {
                // tus 1.0 requires the server to return the authoritative offset.
                // Never infer success from a missing/malformed header: doing so could
                // silently skip bytes and persist a truncated or corrupted medical file.
                final reported = requirePatchOffset(response.headers, expectedOffset);
                offset = reported;
                chunkComplete = true;
              } else if (response.statusCode == 409 || response.statusCode >= 500) {
                offset = await _recoverOffset(client, uploadUri, token, size);
                if (offset < chunkStart) {
                  throw StateError('الخادم أعاد موضع رفع أقدم من الجزء الحالي.');
                }
                chunkComplete = offset > chunkStart;
              } else {
                _throwHttpFailure(response.statusCode, 'تعذر إرسال جزء من الملف.');
              }
            } on IOException {
              attempts++;
              retryCounted = true;
              offset = await _recoverOffset(client, uploadUri, token, size);
              if (offset < chunkStart) {
                throw StateError('الخادم أعاد موضع رفع أقدم من الجزء الحالي.');
              }
              chunkComplete = offset > chunkStart;
            } on TimeoutException {
              attempts++;
              retryCounted = true;
              offset = await _recoverOffset(client, uploadUri, token, size);
              if (offset < chunkStart) {
                throw StateError('الخادم أعاد موضع رفع أقدم من الجزء الحالي.');
              }
              chunkComplete = offset > chunkStart;
            }

            if (!chunkComplete && offset < expectedOffset) {
              // Count each failed attempt once. The previous implementation
              // incremented in the exception handler and again here, consuming
              // two retry slots for one network interruption.
              if (!retryCounted) attempts++;
              if (attempts > _maxChunkRetries) {
                throw StateError('انقطع الاتصال؛ أعد اختيار الملف نفسه لاستئناف الرفع.');
              }
              final delayMilliseconds = 250 * (1 << (attempts - 1));
              await Future.delayed(Duration(milliseconds: delayMilliseconds));
            }
          }

          onProgress?.call(offset, size);
        }
      } finally {
        await source.close();
      }

      Map<String, dynamic>? result;
      try {
        result = await _tryFinalize(client, uploadUri, state, token);
      } on MedicalFileRejectedException {
        await _storage.delete(stateKey);
        rethrow;
      }
      if (result == null) {
        await _storage.delete(stateKey);
        throw StateError('انتهت جلسة الرفع قبل حفظ الملف؛ أعد المحاولة.');
      }
      await _storage.delete(stateKey);
      onProgress?.call(size, size);
      return result;
    } finally {
      client.close(force: true);
    }
  }

  Future<_TusResponse> _head(HttpClient client, Uri uri, String token) =>
      _send(client, 'HEAD', uri, token, headers: {'Tus-Resumable': '1.0.0'});

  Future<int> _recoverOffset(
    HttpClient client,
    Uri uploadUri,
    String token,
    int expectedLength,
  ) async {
    final head = await _head(client, uploadUri, token);
    if (head.statusCode == 404 || head.statusCode == 410) {
      throw StateError('انتهت صلاحية جلسة الرفع؛ أعد اختيار الملف لبدء جلسة جديدة.');
    }
    if (head.statusCode != 200) {
      _throwHttpFailure(head.statusCode, 'تعذر استعادة موضع الرفع.');
    }
    return _readOffset(head, expectedLength);
  }

  int _readOffset(_TusResponse response, int expectedLength) {
    final offset = int.tryParse(response.headers['upload-offset'] ?? '');
    final length = int.tryParse(response.headers['upload-length'] ?? '');
    if (offset == null || length != expectedLength || offset < 0 || offset > expectedLength) {
      throw StateError('الخادم أعاد موضع رفع غير صالح.');
    }
    return offset;
  }

  Future<Map<String, dynamic>?> _tryFinalize(
    HttpClient client,
    Uri uploadUri,
    _UploadState state,
    String token,
  ) async {
    final finalizeUri = Uri.parse(
      uploadUri.toString().replaceFirst(RegExp(r'/+$'), '') + '/finalize',
    );
    final response = await _send(
      client,
      'POST',
      finalizeUri,
      token,
      headers: {HttpHeaders.contentTypeHeader: 'application/json'},
      body: utf8.encode(jsonEncode({'operationId': state.operationId})),
    );

    if (response.statusCode == 200 || response.statusCode == 201) {
      final decoded = jsonDecode(utf8.decode(response.body));
      return Map<String, dynamic>.from(decoded as Map);
    }
    if (response.statusCode == 404 || response.statusCode == 410) return null;
    if (response.statusCode == 422) {
      String? errorCode;
      try {
        final decoded = jsonDecode(utf8.decode(response.body));
        if (decoded is Map) errorCode = decoded['error']?.toString();
      } catch (_) {
        // Preserve a safe generic rejection if the server response is malformed.
      }
      throw MedicalFileRejectedException(
        rejectionMessageForErrorCode(errorCode),
      );
    }
    _throwHttpFailure(response.statusCode, 'تعذر اعتماد الملف الطبي.');
  }

  Future<_TusResponse> _send(
    HttpClient client,
    String method,
    Uri uri,
    String token, {
    Map<String, String> headers = const {},
    List<int>? body,
    bool emptyPost = false,
  }) async {
    if (!_sameOrigin(uri, Uri.parse(api.baseUrl))) {
      throw StateError('رفض عنوان رفع خارج خادم العيادة.');
    }

    final request = await client.openUrl(method, uri).timeout(const Duration(seconds: 20));
    request.followRedirects = false;
    request.maxRedirects = 0;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    headers.forEach((name, value) => request.headers.set(name, value));
    if (body != null) {
      request.contentLength = body.length;
      request.add(body);
    } else if (emptyPost) {
      request.contentLength = 0;
    }

    final response = await request.close().timeout(const Duration(seconds: 45));
    final responseHeaders = <String, String>{};
    response.headers.forEach((name, values) {
      responseHeaders[name.toLowerCase()] = values.join(',');
    });
    final output = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 45))) {
      output.add(chunk);
    }
    return _TusResponse(response.statusCode, responseHeaders, output.takeBytes());
  }

  Future<_UploadState?> _readState(String key) async {
    final raw = await _storage.read(key);
    if (raw == null) return null;
    try {
      return _UploadState.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      await _storage.delete(key);
      return null;
    }
  }

  Future<void> _writeState(String key, _UploadState state) =>
      _storage.write(key, jsonEncode(state.toJson()));

  Future<String> _sha256File(File file) async {
    final output = _DigestSink();
    final input = sha256.startChunkedConversion(output);
    final source = await file.open(mode: FileMode.read);
    try {
      while (true) {
        final chunk = await source.read(chunkBytes);
        if (chunk.isEmpty) break;
        input.add(chunk);
      }
    } finally {
      await source.close();
    }
    input.close();
    return output.value?.toString() ?? (throw StateError('تعذر حساب بصمة الملف.'));
  }

  Map<String, dynamic> _jwtClaims(String token) {
    final parts = token.split('.');
    if (parts.length != 3) throw StateError('رمز الجلسة غير صالح.');
    final normalized = base64Url.normalize(parts[1]);
    return Map<String, dynamic>.from(
      jsonDecode(utf8.decode(base64Url.decode(normalized))) as Map,
    );
  }

  String _encodeMetadata(Map<String, String> values) => values.entries
      .map((entry) => '${entry.key} ${base64.encode(utf8.encode(entry.value))}')
      .join(',');

  String? _safeFileName(String value) {
    final clean = value.replaceAll(String.fromCharCode(92), '/').split('/').last.trim();
    if (clean.isEmpty || clean.length > 180 || clean.contains('..') ||
        clean.runes.any((rune) => rune < 32 || rune == 127)) {
      return null;
    }
    return clean;
  }

  Uri _safeUri(String location, Uri base) {
    final parsed = Uri.parse(location);
    final resolved = parsed.hasScheme ? parsed : base.resolveUri(parsed);
    if (!_sameOrigin(resolved, base) || resolved.userInfo.isNotEmpty ||
        resolved.query.isNotEmpty || resolved.fragment.isNotEmpty) {
      throw StateError('عنوان جلسة الرفع غير موثوق.');
    }
    return resolved;
  }

  bool _sameOrigin(Uri first, Uri second) =>
      first.scheme == second.scheme &&
      first.host.toLowerCase() == second.host.toLowerCase() &&
      first.port == second.port;

  bool _isGuid(String value) => RegExp(
        r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
      ).hasMatch(value);

  Never _throwHttpFailure(int statusCode, String message) {
    if (statusCode == 401) {
      api.onUnauthorized?.call();
    }
    throw HttpException('$message (HTTP $statusCode)');
  }
}

class _TusResponse {
  const _TusResponse(this.statusCode, this.headers, this.body);
  final int statusCode;
  final Map<String, String> headers;
  final List<int> body;
}

class _UploadState {
  const _UploadState({
    required this.uploadUrl,
    required this.operationId,
    required this.clinicId,
    required this.actorId,
    required this.patientId,
    required this.fileName,
    required this.contentType,
    required this.size,
    required this.sha256,
  });

  final String uploadUrl;
  final String operationId;
  final String clinicId;
  final String actorId;
  final String patientId;
  final String fileName;
  final String contentType;
  final int size;
  final String sha256;

  Map<String, dynamic> toJson() => {
        'uploadUrl': uploadUrl,
        'operationId': operationId,
        'clinicId': clinicId,
        'actorId': actorId,
        'patientId': patientId,
        'fileName': fileName,
        'contentType': contentType,
        'size': size,
        'sha256': sha256,
      };

  factory _UploadState.fromJson(Map<String, dynamic> json) => _UploadState(
        uploadUrl: json['uploadUrl'] as String,
        operationId: json['operationId'] as String,
        clinicId: json['clinicId'] as String,
        actorId: json['actorId'] as String,
        patientId: json['patientId'] as String,
        fileName: json['fileName'] as String,
        contentType: json['contentType'] as String,
        size: (json['size'] as num).toInt(),
        sha256: json['sha256'] as String,
      );
}

class MedicalFileRejectedException implements Exception {
  const MedicalFileRejectedException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest digest) {
    value = digest;
  }

  @override
  void close() {}
}
