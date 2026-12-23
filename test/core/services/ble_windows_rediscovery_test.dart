import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_ble/universal_ble.dart';
import 'package:oronbox/src/core/services/ble_windows_rediscovery.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('recognizes Windows BLE address cache lookup failures', () {
    expect(
      isBleDeviceLookupFailure(
        UniversalBleException(
          code: UniversalBleErrorCode.connectionFailed,
          message: 'Failed to get device',
          details: 'Failed to get device',
        ),
      ),
      isTrue,
    );
    expect(
      isBleDeviceLookupFailure(ConnectionException('Failed to get device')),
      isTrue,
    );
    expect(
      isBleDeviceLookupFailure(
        UniversalBleException(
          code: UniversalBleErrorCode.connectionTimeout,
          message: 'Failed to get device',
        ),
      ),
      isFalse,
    );
    expect(
      isBleDeviceLookupFailure(
        UniversalBleException(
          code: UniversalBleErrorCode.connectionFailed,
          message: 'Failed to get services: AccessDenied',
        ),
      ),
      isFalse,
    );
    expect(isBleDeviceLookupFailure(StateError('device busy')), isFalse);
  });

  test(
    'waits for the matching advertisement and connects before stopping scan',
    () async {
      final scanResults = StreamController<BleDevice>.broadcast(sync: true);
      final events = <String>[];
      final started = Completer<void>();
      var scanning = false;
      final connection = withBleRediscoveryScan<String>(
        deviceId: 'C1:89:3C:2A:50:B6',
        scanStream: scanResults.stream,
        startScan: () async {
          scanning = true;
          events.add('start');
          started.complete();
        },
        stopScan: () async {
          if (scanning) events.add('stop');
          scanning = false;
        },
        discoveryTimeout: const Duration(seconds: 2),
        attempt: () async {
          expect(scanning, isTrue);
          events.add('attempt');
          return 'connected';
        },
      );
      await started.future;
      scanResults.add(BleDevice(deviceId: '24:B2:31:D2:C9:43', name: 'Other'));
      scanResults.add(BleDevice(deviceId: 'c1:89:3c:2a:50:b6', name: 'Target'));
      expect(await connection, 'connected');
      expect(scanning, isFalse);
      expect(events, ['start', 'attempt', 'stop']);
      await scanResults.close();
    },
  );

  test(
    'reports timeout when the target never advertises and stops the scan',
    () async {
      final scanResults = StreamController<BleDevice>.broadcast(sync: true);
      final events = <String>[];
      var attempts = 0;
      await expectLater(
        withBleRediscoveryScan<void>(
          deviceId: 'C1:89:3C:2A:50:B6',
          scanStream: scanResults.stream,
          startScan: () async => events.add('start'),
          stopScan: () async => events.add('stop'),
          discoveryTimeout: const Duration(milliseconds: 40),
          attempt: () async => attempts += 1,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(attempts, 0);
      expect(events, ['stop', 'start', 'stop']);
      await scanResults.close();
    },
  );

  test('stops the scan when the reconnect attempt fails', () async {
    final scanResults = StreamController<BleDevice>.broadcast(sync: true);
    final events = <String>[];
    final started = Completer<void>();
    final connection = withBleRediscoveryScan<void>(
      deviceId: 'C1:89:3C:2A:50:B6',
      scanStream: scanResults.stream,
      startScan: () async {
        events.add('start');
        started.complete();
      },
      stopScan: () async => events.add('stop'),
      discoveryTimeout: const Duration(seconds: 2),
      attempt: () async {
        events.add('attempt');
        throw StateError('refused');
      },
    );
    await started.future;
    scanResults.add(BleDevice(deviceId: 'C1:89:3C:2A:50:B6', name: 'Target'));
    await expectLater(connection, throwsA(isA<StateError>()));
    expect(events, ['stop', 'start', 'attempt', 'stop']);
    await scanResults.close();
  });
}
