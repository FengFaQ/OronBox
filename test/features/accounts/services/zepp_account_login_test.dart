import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/accounts/services/zepp_account_login.dart';

String _hex(List<int> bytes) =>
    bytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();

void main() {
  const fields = <MapEntry<String, String>>[
    MapEntry('emailOrPhone', 'user@example.com'),
    MapEntry('state', 'REDIRECTION'),
    MapEntry('client_id', 'HuaMi'),
    MapEntry('password', 'secret'),
    MapEntry(
      'redirect_uri',
      'https://s3-us-west-2.amazonaws.com/hm-registration/successsignin.html',
    ),
    MapEntry('region', 'us-west-2'),
    MapEntry('token', 'access'),
    MapEntry('token', 'refresh'),
    MapEntry('country_code', 'US'),
  ];

  test(
    'form encoding keeps repeated token fields and encodes reserved values',
    () {
      final encoded = encodeZeppForm(fields);
      expect(
        encoded,
        'emailOrPhone=user%40example.com&state=REDIRECTION&client_id=HuaMi&'
        'password=secret&redirect_uri=https%3A%2F%2Fs3-us-west-2.amazonaws.com'
        '%2Fhm-registration%2Fsuccesssignin.html&region=us-west-2&token=access'
        '&token=refresh&country_code=US',
      );
    },
  );

  test(
    'login payload matches AES-128-CBC PKCS7 vector from the Zepp protocol',
    () {
      final encrypted = encryptZeppLoginPayload(fields);
      expect(encrypted.length, 240);
      expect(
        _hex(encrypted),
        'd0cf0fa687a5bfe82abba5bb634257589c512d03701e40e98e46a92aa1036efe'
        '8fe30fc2519f1c527578d955fd5f62dea2b5c13a68b3f8d5f7df7ef510bce2c4'
        '97d440ff2ae67de1dae6f254529b973723499ad2332f00e019fd0aa88dd6cb67'
        '6f0d82fa2c6339026236f799314c7ea3dc913cbafd8568e2bb881fe43d941958'
        'c7242ea84ed187eb751bc3ef2d7d677608f797524f64297375e682963ef1da05'
        '91d04c950524fdb039b1cb21ab6471e4f761e27592c544812dc0fb2f0b49519c'
        'aa79f624afb69c733e6fec91d8dafc1f9a9f676f271eeab99353fad65abeccff'
        '2e8bde708e326cd6cdaede6ee33d1e77',
      );
      expect(
        utf8.decode(encrypted, allowMalformed: true),
        isNot(contains('secret')),
      );
    },
  );

  test('generateZeppDeviceId returns a version 4 UUID', () {
    final id = generateZeppDeviceId();
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(id),
      isTrue,
    );
  });

  test(
    'loginZeppAccount reads tokens from the redirect and exchanges them',
    () async {
      final requests = <RequestOptions>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requests.add(options);
            if (options.uri.toString() ==
                'https://api-user-us2.zepp.com/v2/registrations/tokens') {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 303,
                  headers: Headers.fromMap({
                    'location': [
                      'https://s3-us-west-2.amazonaws.com/hm-registration/successsignin.html?access=access-demo&refresh=refresh-demo',
                    ],
                  }),
                  data: '',
                ),
              );
              return;
            }
            if (options.uri.toString() ==
                'https://api-mifit-us2.zepp.com/v2/client/login') {
              handler.resolve(
                Response<Object?>(
                  requestOptions: options,
                  statusCode: 200,
                  headers: Headers.fromMap({
                    'content-type': ['application/json'],
                  }),
                  data: jsonEncode({
                    'token_info': {
                      'app_token': 'app-demo',
                      'user_id': '12345',
                      'login_token': 'login-demo',
                    },
                  }),
                ),
              );
              return;
            }
            handler.reject(
              DioException(
                requestOptions: options,
                message: 'Unexpected request ${options.uri}',
              ),
            );
          },
        ),
      );
      final result = await loginZeppAccount(
        dio: dio,
        username: 'user@example.com',
        password: 'secret',
      );
      expect(result.appToken, 'app-demo');
      expect(result.userId, '12345');
      expect(result.raw['login_token'], 'login-demo');
      expect(requests, hasLength(2));
      expect(requests.first.method, 'POST');
      expect(requests.first.headers['x-hm-ekv'], '1');
      expect(requests.first.headers['appname'], 'com.huami.midong');
      expect(requests.first.followRedirects, isFalse);
      expect(requests.first.data, isA<Uint8List>());
      expect(
        utf8.decode(requests.first.data as List<int>, allowMalformed: true),
        isNot(contains('secret')),
      );
      expect(requests[1].data.toString(), contains('code=access-demo'));
      expect(requests[1].headers['appname'], 'com.huami.webapp');
    },
  );

  test('loginZeppAccount rejects a redirect without tokens', () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 303,
              headers: Headers.fromMap({
                'location': [
                  'https://s3-us-west-2.amazonaws.com/hm-registration/successsignin.html?error=0101',
                ],
              }),
              data: '',
            ),
          );
        },
      ),
    );
    await expectLater(
      loginZeppAccount(dio: dio, username: 'user@example.com', password: 'bad'),
      throwsA(isA<ZeppCredentialsRejected>()),
    );
  });
}
