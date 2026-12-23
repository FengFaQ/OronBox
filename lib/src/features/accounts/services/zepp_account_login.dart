import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:pointycastle/export.dart';

/// Result of the Zepp / Zepp Life email and password sign-in flow.
class ZeppAccountLoginResult {
  const ZeppAccountLoginResult({
    required this.appToken,
    required this.userId,
    required this.raw,
  });

  final String appToken;
  final String userId;
  final Map<String, Object?> raw;
}

/// The account server rejected the supplied email or password.
class ZeppCredentialsRejected implements Exception {
  const ZeppCredentialsRejected(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The modern sign-in endpoint could not be used; callers may use the legacy exchange.
class ZeppAccountLoginUnavailable implements Exception {
  const ZeppAccountLoginUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

const _tokensUrl = 'https://api-user-us2.zepp.com/v2/registrations/tokens';
const _loginUrl = 'https://api-mifit-us2.zepp.com/v2/client/login';
const _redirectUri =
    'https://s3-us-west-2.amazonaws.com/hm-registration/successsignin.html';
const _appName = 'com.huami.midong';
const _appVersion = '9.12.5';
const _appVersionCode = '151689';
const _userAgent = 'Zepp/9.12.5 (Pixel 4; Android 12; Density/2.75)';
const _encryptionKey = 'xeNtBVqzDc6tuNTh';
const _encryptionIv = 'MAAAYAAAAAAAAABg';

/// Signs in with the current Zepp account protocol.
///
/// The password only travels inside the AES-128-CBC encrypted form body that
/// the official Zepp app uses. Tokens are returned to the caller and never logged.
Future<ZeppAccountLoginResult> loginZeppAccount({
  required Dio dio,
  required String username,
  required String password,
}) async {
  final access = await _requestAccessToken(
    dio,
    username: username,
    password: password,
  );
  final raw = await _requestAppToken(dio, accessToken: access);
  final appToken = raw['app_token']?.toString() ?? '';
  final userId = raw['user_id']?.toString() ?? '';
  if (appToken.isEmpty || userId.isEmpty) {
    throw const ZeppAccountLoginUnavailable(
      'Zepp login did not return an app token',
    );
  }
  return ZeppAccountLoginResult(appToken: appToken, userId: userId, raw: raw);
}

Future<String> _requestAccessToken(
  Dio dio, {
  required String username,
  required String password,
}) async {
  final fields = <MapEntry<String, String>>[
    MapEntry('emailOrPhone', username),
    const MapEntry('state', 'REDIRECTION'),
    const MapEntry('client_id', 'HuaMi'),
    MapEntry('password', password),
    const MapEntry('redirect_uri', _redirectUri),
    const MapEntry('region', 'us-west-2'),
    const MapEntry('token', 'access'),
    const MapEntry('token', 'refresh'),
    const MapEntry('country_code', 'US'),
  ];
  late final Response<String> response;
  try {
    response = await dio.post<String>(
      _tokensUrl,
      data: encryptZeppLoginPayload(fields),
      options: Options(
        contentType: 'application/x-www-form-urlencoded; charset=UTF-8',
        responseType: ResponseType.plain,
        followRedirects: false,
        validateStatus: (status) => status != null && status < 500,
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
        headers: {
          'app_name': _appName,
          'appname': _appName,
          'cv': '${_appVersionCode}_$_appVersion',
          'v': '2.0',
          'appplatform': 'android_phone',
          'vb': '202509151347',
          'vn': _appVersion,
          'user-agent': _userAgent,
          'x-hm-ekv': '1',
        },
      ),
    );
  } on DioException catch (error) {
    throw ZeppAccountLoginUnavailable(error.message ?? error.toString());
  }
  final status = response.statusCode ?? 0;
  if (status != 303) {
    if (status >= 400 && status < 500) {
      throw ZeppCredentialsRejected('Zepp rejected the sign-in (HTTP $status)');
    }
    throw ZeppAccountLoginUnavailable(
      'Unexpected Zepp token response: HTTP $status',
    );
  }
  final location = response.headers.value('location');
  final redirect = location == null ? null : Uri.tryParse(location);
  final access = redirect?.queryParameters['access'] ?? '';
  final refresh = redirect?.queryParameters['refresh'] ?? '';
  if (redirect == null || access.isEmpty || refresh.isEmpty) {
    throw const ZeppCredentialsRejected(
      'Huami account username or password is incorrect',
    );
  }
  return access;
}

Future<Map<String, Object?>> _requestAppToken(
  Dio dio, {
  required String accessToken,
}) async {
  final fields = <MapEntry<String, String>>[
    MapEntry('code', accessToken),
    MapEntry('device_id', generateZeppDeviceId()),
    const MapEntry('device_model', 'android_phone'),
    const MapEntry('app_version', _appVersion),
    const MapEntry(
      'dn',
      'api-mifit.zepp.com,api-user.zepp.com,api-mifit.zepp.com,api-watch.zepp.com,'
      'app-analytics.zepp.com,auth.zepp.com,api-analytics.zepp.com',
    ),
    const MapEntry('third_name', 'huami'),
    const MapEntry('source', 'com.huami.watch.hmwatchmanager:9.12.5:151689'),
    const MapEntry('app_name', _appName),
    const MapEntry('country_code', 'US'),
    const MapEntry('grant_type', 'access_token'),
    const MapEntry('allow_registration', 'false'),
    const MapEntry('lang', 'en'),
    const MapEntry('countryState', 'US-NY'),
  ];
  late final Response<Object?> response;
  try {
    response = await dio.post<Object?>(
      _loginUrl,
      data: encodeZeppForm(fields),
      options: Options(
        contentType: 'application/x-www-form-urlencoded; charset=UTF-8',
        responseType: ResponseType.json,
        receiveTimeout: const Duration(seconds: 20),
        sendTimeout: const Duration(seconds: 20),
        headers: {
          'app_name': 'com.huami.webapp',
          'appname': 'com.huami.webapp',
          'origin': 'https://user.zepp.com',
          'referer': 'https://user.zepp.com/',
          'user-agent':
              'Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0',
          'accept': 'application/json, text/plain, */*',
          'accept-language': 'en-US,en;q=0.5',
        },
      ),
    );
  } on DioException catch (error) {
    final status = error.response?.statusCode;
    if (status == 400 || status == 401 || status == 403) {
      throw const ZeppCredentialsRejected(
        'Huami account username or password is incorrect',
      );
    }
    throw ZeppAccountLoginUnavailable(error.message ?? error.toString());
  }
  final status = response.statusCode ?? 0;
  if (status < 200 || status >= 300) {
    if (status >= 400 && status < 500) {
      throw const ZeppCredentialsRejected(
        'Huami account username or password is incorrect',
      );
    }
    throw ZeppAccountLoginUnavailable(
      'Zepp account login returned HTTP $status',
    );
  }
  final body = decodeZeppJson(response.data);
  final info = body['token_info'];
  if (info is! Map) {
    throw const ZeppAccountLoginUnavailable(
      'Zepp login response has no token_info',
    );
  }
  return info.cast<String, Object?>();
}

String encodeZeppForm(List<MapEntry<String, String>> fields) => fields
    .map(
      (entry) =>
          '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
    )
    .join('&');

/// Encrypts a login form with the fixed request key published in Zepp's client protocol.
Uint8List encryptZeppLoginPayload(List<MapEntry<String, String>> fields) {
  final cipher = PaddedBlockCipher('AES/CBC/PKCS7')
    ..init(
      true,
      PaddedBlockCipherParameters<ParametersWithIV<KeyParameter>, Null>(
        ParametersWithIV<KeyParameter>(
          KeyParameter(Uint8List.fromList(utf8.encode(_encryptionKey))),
          Uint8List.fromList(utf8.encode(_encryptionIv)),
        ),
        null,
      ),
    );
  final plain = Uint8List.fromList(utf8.encode(encodeZeppForm(fields)));
  return cipher.process(plain);
}

String generateZeppDeviceId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String hex(int value) => value.toRadixString(16).padLeft(2, '0');
  return '${bytes.sublist(0, 4).map(hex).join()}-'
      '${bytes.sublist(4, 6).map(hex).join()}-'
      '${bytes.sublist(6, 8).map(hex).join()}-'
      '${bytes.sublist(8, 10).map(hex).join()}-'
      '${bytes.sublist(10).map(hex).join()}';
}

/// Decodes JSON responses that may arrive as maps, text, or bytes.
Map<String, Object?> decodeZeppJson(Object? data) {
  try {
    if (data is Map) return data.cast<String, Object?>();
    if (data is List<int>) {
      final decoded = jsonDecode(utf8.decode(data));
      if (decoded is Map) return decoded.cast<String, Object?>();
    }
    if (data is String && data.trim().isNotEmpty) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return decoded.cast<String, Object?>();
    }
  } on FormatException {
    // Fall through to the typed failure below.
  }
  throw const FormatException('Unexpected JSON response from Zepp');
}
