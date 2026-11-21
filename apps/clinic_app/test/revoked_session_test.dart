import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/api.dart';

void main() {
  test('HTTP 401 clears token and calls revocation handler', () async {
    final server=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
    final serving=server.listen((request) async {
      request.response.statusCode=HttpStatus.unauthorized;
      await request.response.close();
    });
    try {
      final api=DentalApi('http://127.0.0.1:' + server.port.toString());
      var fired=0;
      api.accessToken='FAKE_TEST_TOKEN';
      api.onUnauthorized=()=>fired++;
      await expectLater(api.call('GET','/api/v1/me'),throwsException);
      expect(api.accessToken,isNull);
      expect(fired,1);
    } finally {
      await serving.cancel();
      await server.close(force:true);
    }
  });
}
