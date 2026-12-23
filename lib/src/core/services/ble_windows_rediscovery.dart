import 'dart:async';

import 'package:universal_ble/universal_ble.dart';

/// Whether [error] is Windows' failure to resolve a BLE address from its cache.
bool isBleDeviceLookupFailure(Object error) {
  final isLookupMessage = error.toString().toLowerCase().contains(
    'failed to get device',
  );
  if (!isLookupMessage) return false;
  if (error is UniversalBleException) {
    return error.code == UniversalBleErrorCode.connectionFailed;
  }
  return true;
}

/// Rediscovers [deviceId] through a live advertisement scan before calling
/// [attempt]. The scan stays active until [attempt] finishes because Windows
/// only resolves unpaired BLE addresses while they are in its recent-scan cache.
Future<T> withBleRediscoveryScan<T>({
  required String deviceId,
  required Stream<BleDevice> scanStream,
  required Future<void> Function() startScan,
  required Future<void> Function() stopScan,
  required Future<T> Function() attempt,
  required Duration discoveryTimeout,
}) async {
  final target = UniversalBle.canonicalDeviceId(deviceId);
  final found = Completer<void>();
  StreamSubscription<BleDevice>? subscription;
  var scanRequested = false;
  try {
    try {
      await stopScan().timeout(const Duration(seconds: 2));
    } catch (_) {
      // A stopped or absent scan is the expected starting state.
    }
    subscription = scanStream.listen(
      (device) {
        if (!found.isCompleted &&
            UniversalBle.canonicalDeviceId(device.deviceId) == target) {
          found.complete();
        }
      },
      onError: (Object _) {
        // Keep waiting for an advertisement; timeout reports the failure.
      },
    );
    scanRequested = true;
    await startScan();
    await found.future.timeout(
      discoveryTimeout,
      onTimeout: () =>
          throw TimeoutException('BLE rediscovery did not find $deviceId'),
    );
    return await attempt();
  } finally {
    await subscription?.cancel();
    if (scanRequested) {
      try {
        await stopScan().timeout(const Duration(seconds: 3));
      } catch (_) {
        // The original failure or the connection result takes precedence.
      }
    }
  }
}
