import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart' as pc;

/// Generated at test time. No private signing keys are checked into the repo.
class OfflineLeaseFixture {
  OfflineLeaseFixture() {
    final random = pc.FortunaRandom()
      ..seed(
        pc.KeyParameter(
          Uint8List.fromList(
            List<int>.generate(32, (_) => Random.secure().nextInt(256)),
          ),
        ),
      );
    final generator = pc.RSAKeyGenerator()
      ..init(
        pc.ParametersWithRandom(
          pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64),
          random,
        ),
      );
    final pair = generator.generateKeyPair();
    _privateKey = pair.privateKey;
    final publicKey = pair.publicKey;
    publicKeyJwk = jsonEncode({
      'kty': 'RSA',
      'alg': 'RS256',
      'use': 'sig',
      'kid': keyId,
      'n': _integer(publicKey.modulus!),
      'e': _integer(publicKey.exponent!),
    });
  }

  static const keyId = 'generated-test-lease-key';
  late final pc.RSAPrivateKey _privateKey;
  late final String publicKeyJwk;

  static String _encode(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  static String _integer(BigInt value) {
    final hex = value.toRadixString(16);
    final padded = hex.length.isOdd ? '0$hex' : hex;
    return _encode(
      List<int>.generate(
        padded.length ~/ 2,
        (i) => int.parse(padded.substring(i * 2, i * 2 + 2), radix: 16),
      ),
    );
  }

  String sign(Map<String, Object?> payload, {Map<String, Object?>? header}) {
    final encodedHeader = _encode(
      utf8.encode(
        jsonEncode(header ?? {'alg': 'RS256', 'kid': keyId, 'typ': 'JWT'}),
      ),
    );
    final encodedPayload = _encode(utf8.encode(jsonEncode(payload)));
    final input = '$encodedHeader.$encodedPayload';
    final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
      ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(_privateKey));
    final signature = signer.generateSignature(
      Uint8List.fromList(utf8.encode(input)),
    );
    return '$input.${_encode(signature.bytes)}';
  }
}
