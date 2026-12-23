import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/accounts/services/zepp_life_device_service.dart';

final _sampleResponse = <String, Object?>{
  'items': [
    {
      'deviceId': 'device-1',
      'displayName': 'Amazfit T-Rex 3',
      'macAddress': 'aa:bb:cc:dd:ee:01',
      'activeStatus': 1,
      'bindingStatus': 1,
      'firmwareVersion': '3.0.1',
      'additionalInfo': jsonEncode({
        'auth_key': '0x0123456789ABCDEF0123456789abcdef',
        'sn': 'SN-ONE',
        'huamiModel': 'Amazfit T-Rex 3',
      }),
    },
    {
      'deviceId': 'device-2',
      'displayName': '',
      'deviceName': 'My Band',
      'macAddress': 'aa-bb-cc-dd-ee-02',
      'activeStatus': 0,
      'bindingStatus': 1,
      'additionalInfo': <String, Object?>{
        'authKey': 'FEDCBA9876543210FEDCBA9876543210',
        'SN': 'SN-TWO',
        'fw_version': '2.1.0',
      },
    },
    {
      'deviceId': 'missing-key',
      'displayName': 'No key',
      'macAddress': 'aa:bb:cc:dd:ee:03',
      'additionalInfo': '{"auth_key":"not-a-key"}',
    },
    {
      'deviceId': 'missing-mac',
      'displayName': 'No address',
      'macAddress': 'not-a-mac',
      'additionalInfo': '{"auth_key":"0123456789abcdef0123456789abcdef"}',
    },
    {
      'deviceId': 'duplicate-lower-score',
      'displayName': 'Duplicate inactive',
      'macAddress': 'AA:BB:CC:DD:EE:01',
      'activeStatus': 0,
      'bindingStatus': 0,
      'additionalInfo': '{"auth_key":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}',
    },
  ],
};

void main() {
  test('parseZeppLifeDeviceList extracts and normalizes credentials', () {
    final devices = parseZeppLifeDeviceList(jsonEncode(_sampleResponse));
    expect(devices, hasLength(2));
    final first = devices.first;
    expect(first.name, 'Amazfit T-Rex 3');
    expect(first.model, 'Amazfit T-Rex 3');
    expect(first.mac, 'AA:BB:CC:DD:EE:01');
    expect(first.authKey, '0123456789abcdef0123456789abcdef');
    expect(first.firmwareVersion, '3.0.1');
    expect(first.serialNumber, 'SN-ONE');
    final second = devices.last;
    expect(second.name, 'My Band');
    expect(second.model, 'My Band');
    expect(second.mac, 'AA:BB:CC:DD:EE:02');
    expect(second.authKey, 'fedcba9876543210fedcba9876543210');
    expect(second.firmwareVersion, '2.1.0');
    expect(second.serialNumber, 'SN-TWO');
  });

  test('parseZeppLifeDeviceList accepts decoded response maps', () {
    final devices = parseZeppLifeDeviceList(_sampleResponse);
    expect(devices.map((device) => device.mac), [
      'AA:BB:CC:DD:EE:01',
      'AA:BB:CC:DD:EE:02',
    ]);
  });

  test('fetchBoundDevices requests devices with the app token', () async {
    final requests = <RequestOptions>[];
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          handler.resolve(
            Response<Object?>(
              requestOptions: options,
              statusCode: 200,
              data: jsonEncode(_sampleResponse),
            ),
          );
        },
      ),
    );
    final service = ZeppLifeDeviceService(dio: dio);
    final devices = await service.fetchBoundDevices(
      appToken: 'app-token-demo',
      userId: '42',
    );
    expect(devices, hasLength(2));
    expect(requests, hasLength(1));
    final request = requests.single;
    expect(request.uri.host, 'api-mifit.zepp.com');
    expect(request.uri.path, '/users/42/devices');
    expect(request.uri.query, contains('userid=42'));
    expect(request.uri.query, contains('enableMultiDevice=true'));
    expect('r='.allMatches(request.uri.query).length, 2);
    expect(request.headers['apptoken'], 'app-token-demo');
    expect(request.headers['appname'], 'com.huami.midong');
    expect(request.headers['x-request-id'], isNotEmpty);
    expect(request.uri.toString(), isNot(contains('app-token-demo')));
  });

  test(
    'fetchBoundDevices falls back to another regional host after 401',
    () async {
      final hosts = <String>[];
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            hosts.add(options.uri.host);
            if (options.uri.host == 'api-mifit.zepp.com') {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  response: Response<Object?>(
                    requestOptions: options,
                    statusCode: 401,
                    data: '{"message":"invalid token"}',
                  ),
                ),
              );
              return;
            }
            handler.resolve(
              Response<Object?>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode(_sampleResponse),
              ),
            );
          },
        ),
      );
      final devices = await ZeppLifeDeviceService(dio: dio)
          .fetchBoundDevices(appToken: 'app-token-demo', userId: '42');
      expect(devices, hasLength(2));
      expect(hosts, ['api-mifit.zepp.com', 'api-mifit-cn.huami.com']);
    },
  );

  test(
    'fetchBoundDevices reports rejected sessions after all hosts refuse',
    () async {
      var requestCount = 0;
      final dio = Dio();
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            requestCount += 1;
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response<Object?>(
                  requestOptions: options,
                  statusCode: 401,
                  data: '{"message":"invalid token"}',
                ),
              ),
            );
          },
        ),
      );
      await expectLater(
        ZeppLifeDeviceService(dio: dio)
            .fetchBoundDevices(appToken: 'expired', userId: '42'),
        throwsA(isA<ZeppLifeSessionRejected>()),
      );
      expect(requestCount, 4);
    },
  );

  test('fetchBoundDevices requires a signed-in account', () async {
    final service = ZeppLifeDeviceService(dio: Dio());
    await expectLater(
      service.fetchBoundDevices(appToken: '', userId: '42'),
      throwsA(isA<StateError>()),
    );
  });
}
