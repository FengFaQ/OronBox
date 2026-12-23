import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:oronbox/src/core/logging/logging_service.dart';
import 'package:oronbox/src/core/network/app_http_transport.dart';
import 'package:oronbox/src/features/accounts/models/mi_account_models.dart';
import 'package:oronbox/src/features/accounts/services/zepp_account_login.dart';
import 'package:uuid/uuid.dart';

/// The Zepp account session rejected the stored app token.
class ZeppLifeSessionRejected implements Exception {
  const ZeppLifeSessionRejected();

  @override
  String toString() => 'Huami account session expired';
}

/// Reads bound devices and their pairing keys from Zepp Life's account service.
class ZeppLifeDeviceService {
  ZeppLifeDeviceService({Dio? dio}) : _dio = dio ?? createAppHttpTransport();

  static final _log = getLogger('ZeppLifeDeviceService');
  static const _channel = 'a100900101016';
  static const _appName = 'com.huami.midong';
  static const _versionName = '9.12.5';
  static const _versionCode = '151689';
  static const _versionIv = '${_versionCode}_$_versionName';
  static const _buildStamp = '202509151347';
  static const _userAgent =
      'Zepp/9.12.5 (Pixel 4; Android 12; Density/2.75)';
  static const _hosts = [
    'https://api-mifit.zepp.com',
    'https://api-mifit-cn.huami.com',
    'https://api-mifit-us2.zepp.com',
    'https://api-mifit-us3.zepp.com',
  ];

  final Dio _dio;

  Future<List<MiCloudDevice>> fetchBoundDevices({
    required String appToken,
    required String userId,
  }) async {
    if (appToken.trim().isEmpty || userId.trim().isEmpty) {
      throw StateError('huami account is not signed in');
    }
    List<MiCloudDevice>? emptyListing;
    var rejected = false;
    DioException? networkFailure;
    FormatException? invalidResponse;
    for (final host in _hosts) {
      try {
        final devices = await _fetchFromHost(host, appToken, userId);
        if (devices.isNotEmpty) return devices;
        emptyListing ??= devices;
      } on _ZeppSessionRejected {
        rejected = true;
      } on DioException catch (error) {
        networkFailure = error;
      } on FormatException catch (error) {
        invalidResponse = error;
      }
    }
    if (emptyListing != null) return emptyListing;
    if (rejected) throw const ZeppLifeSessionRejected();
    if (networkFailure != null) throw networkFailure;
    if (invalidResponse != null) throw invalidResponse;
    return const [];
  }

  Future<List<MiCloudDevice>> _fetchFromHost(
    String host,
    String appToken,
    String userId,
  ) async {
    final requestId = const Uuid().v4();
    final uri = Uri.parse(
      '$host/users/${Uri.encodeComponent(userId)}/devices?${_query(requestId, userId)}',
    );
    final Response<Object?> response;
    try {
      response = await _dio.getUri<Object?>(
        uri,
        options: Options(
          responseType: ResponseType.plain,
          receiveTimeout: const Duration(seconds: 20),
          sendTimeout: const Duration(seconds: 20),
          headers: {
            'hm-privacy-diagnostics': 'false',
            'country': 'US',
            'appplatform': 'android_phone',
            'hm-privacy-ceip': 'true',
            'x-request-id': requestId,
            'timezone': 'Europe/London',
            'channel': _channel,
            'vb': _buildStamp,
            'cv': _versionIv,
            'appname': _appName,
            'v': '2.0',
            'vn': _versionName,
            'apptoken': appToken,
            'lang': 'en_US',
            'user-agent': _userAgent,
          },
        ),
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == 401 || status == 403) {
        throw const _ZeppSessionRejected();
      }
      rethrow;
    }
    final devices = parseZeppLifeDeviceList(response.data);
    _log.info(
      'Zepp Life returned ${devices.length} bound device(s) with credentials',
    );
    return devices;
  }

  String _query(String requestId, String userId) {
    final random = Random.secure();
    final appId = StringBuffer()..write(1 + random.nextInt(9));
    for (var index = 0; index < 19; index += 1) {
      appId.write(random.nextInt(10));
    }
    final entries = <MapEntry<String, String>>[
      MapEntry('r', requestId),
      MapEntry('r', requestId),
      const MapEntry('enableMultiDeviceOnMultiType', 'true'),
      const MapEntry('enableMultiDeviceOnMultiType', 'true'),
      MapEntry('userid', userId),
      MapEntry('appid', appId.toString()),
      const MapEntry('channel', _channel),
      const MapEntry('country', 'US'),
      const MapEntry('cv', _versionIv),
      const MapEntry('device', 'android_32'),
      const MapEntry('device_type', 'android_phone'),
      const MapEntry('enableMultiDevice', 'true'),
      const MapEntry('lang', 'en_US'),
      const MapEntry('timezone', 'Europe/London'),
      const MapEntry('v', '2.0'),
    ];
    return entries
        .map(
          (entry) =>
              '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
        )
        .join('&');
  }
}

class _ZeppSessionRejected implements Exception {
  const _ZeppSessionRejected();
}

/// Parses a Zepp Life `users/{id}/devices` reply into importable credentials.
///
/// Entries need a valid Bluetooth address and a 32-hex `auth_key` inside the
/// JSON-encoded `additionalInfo` field; incomplete records are ignored.
List<MiCloudDevice> parseZeppLifeDeviceList(Object? data) {
  final root = decodeZeppJson(data);
  final rawItems = root['items'];
  if (rawItems == null) return const [];
  if (rawItems is! List) {
    throw const FormatException('Zepp Life device list has invalid items');
  }
  final candidates = <String, _ZeppCandidate>{};
  for (final rawItem in rawItems) {
    if (rawItem is! Map) continue;
    final item = rawItem.cast<String, Object?>();
    final device = _parseZeppDevice(item);
    if (device == null) continue;
    final candidate = _ZeppCandidate(
      device: device,
      active: _intValue(item['activeStatus']) == 1,
      bound: _intValue(item['bindingStatus']) == 1,
    );
    final existing = candidates[device.mac];
    if (existing == null || candidate.score > existing.score) {
      candidates[device.mac] = candidate;
    }
  }
  final sorted = candidates.values.toList()
    ..sort((left, right) {
      final score = right.score.compareTo(left.score);
      if (score != 0) return score;
      return left.device.name.toLowerCase().compareTo(
        right.device.name.toLowerCase(),
      );
    });
  return [for (final candidate in sorted) candidate.device];
}

class _ZeppCandidate {
  const _ZeppCandidate({
    required this.device,
    required this.active,
    required this.bound,
  });

  final MiCloudDevice device;
  final bool active;
  final bool bound;

  int get score => (bound ? 2 : 0) + (active ? 1 : 0);
}

MiCloudDevice? _parseZeppDevice(Map<String, Object?> item) {
  final mac = _normalizeZeppMac(item['macAddress'] ?? item['mac']);
  if (mac == null) return null;
  final additional = _additionalInfo(item['additionalInfo']);
  final authKey = _normalizeZeppAuthKey(
    _firstString([
      additional['auth_key'],
      additional['authKey'],
      item['authKey'],
      item['auth_key'],
    ]),
  );
  if (authKey == null) return null;
  final displayName = _firstString([
    item['displayName'],
    item['deviceName'],
    item['name'],
    additional['displayName'],
    additional['deviceName'],
    additional['name'],
  ]);
  final model = _firstString([
    item['systemModel'],
    item['model'],
    item['deviceModel'],
    item['productModel'],
    additional['huamiModel'],
    additional['model'],
    additional['productModel'],
    additional['systemModel'],
  ]);
  final name = displayName.isNotEmpty
      ? displayName
      : model.isNotEmpty
      ? model
      : _firstString([item['deviceId'], additional['sn'], additional['SN']]);
  return MiCloudDevice(
    name: name,
    model: model.isNotEmpty ? model : name,
    mac: mac,
    authKey: authKey,
    firmwareVersion: _firstString([
      item['firmwareVersion'],
      item['fwVersion'],
      additional['fw_version'],
      additional['firmwareVersion'],
    ]),
    serialNumber: _firstString([
      item['sn'],
      item['SN'],
      additional['sn'],
      additional['SN'],
      additional['serialNumber'],
    ]),
  );
}

Map<String, Object?> _additionalInfo(Object? raw) {
  if (raw is Map) return raw.cast<String, Object?>();
  if (raw is! String || raw.trim().isEmpty) return const {};
  try {
    final decoded = jsonDecode(raw);
    return decoded is Map ? decoded.cast<String, Object?>() : const {};
  } on FormatException {
    return const {};
  }
}

String _firstString(Iterable<Object?> values) {
  for (final value in values) {
    final text = value?.toString().trim() ?? '';
    if (text.isNotEmpty && text.toLowerCase() != 'null') return text;
  }
  return '';
}

int? _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}

String? _normalizeZeppMac(Object? raw) {
  if (raw is! String) return null;
  final hex = raw.trim().replaceAll(RegExp(r'[:\-]'), '').toUpperCase();
  if (!RegExp(r'^[0-9A-F]{12}$').hasMatch(hex)) return null;
  return [
    for (var index = 0; index < 12; index += 2)
      hex.substring(index, index + 2),
  ].join(':');
}

String? _normalizeZeppAuthKey(Object? raw) {
  if (raw is! String) return null;
  var value = raw.trim().toLowerCase();
  if (value.startsWith('0x')) value = value.substring(2);
  value = value.replaceAll(RegExp(r'[\s:\-]'), '');
  return RegExp(r'^[0-9a-f]{32}$').hasMatch(value) ? value : null;
}
