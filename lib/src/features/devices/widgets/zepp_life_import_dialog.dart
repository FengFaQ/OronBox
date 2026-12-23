import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/app/utils/error_localization.dart';
import 'package:oronbox/src/app/widgets/app_scaffold_messenger.dart';
import 'package:oronbox/src/features/accounts/application/host_accounts.dart';
import 'package:oronbox/src/features/accounts/models/mi_account_models.dart';
import 'package:oronbox/src/features/accounts/widgets/huami_account_login_dialog.dart';
import 'package:oronbox/src/features/devices/controllers/device_manager.dart';

Future<void> showZeppLifeDeviceImportDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final importedName = await showDialog<String>(
    context: context,
    builder: (_) => const ZeppLifeDeviceImportDialog(),
  );
  if (!context.mounted || importedName == null) return;
  appScaffoldMessengerOf(context).showSnackBar(
    SnackBar(
      content: Text(
        AppLocalizations.of(context)!.settingsWearableLogImportedDevice(
          importedName,
        ),
      ),
    ),
  );
}

class ZeppLifeDeviceImportDialog extends ConsumerStatefulWidget {
  const ZeppLifeDeviceImportDialog({super.key});

  @override
  ConsumerState<ZeppLifeDeviceImportDialog> createState() =>
      _ZeppLifeDeviceImportDialogState();
}

class _ZeppLifeDeviceImportDialogState
    extends ConsumerState<ZeppLifeDeviceImportDialog> {
  List<MiCloudDevice>? _devices;
  String? _error;
  bool _loading = false;
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref.read(hostAccountsProvider.notifier).refresh();
      if (!mounted) return;
      if (!ref.read(hostAccountsProvider).amazfit.isSignedIn) {
        setState(() {
          _loading = false;
          _devices = null;
          _error = null;
        });
        return;
      }
      final found = await ref
          .read(hostAccountsProvider.notifier)
          .fetchZeppLifeDevices();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _devices = found;
        _error = found.isEmpty
            ? AppLocalizations.of(context)!.zeppLifeImportNoDevices
            : null;
      });
    } catch (error) {
      if (error is HostCommandException &&
          error.code == 'huami_account_required') {
        await ref.read(hostAccountsProvider.notifier).refresh();
      }
      if (!mounted) return;
      setState(() {
        _loading = false;
        _devices = null;
        _error = localizedErrorMessage(AppLocalizations.of(context)!, error);
      });
    }
  }

  Future<void> _signIn() async {
    final signedIn = await showHuamiAccountLoginDialog(context, ref);
    if (!mounted || !signedIn) return;
    await _load();
  }

  Future<void> _import(MiCloudDevice device) async {
    if (_importing || _loading) return;
    final l10n = AppLocalizations.of(context)!;
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final count = await ref
          .read(deviceManagerProvider.notifier)
          .importZeppLifeDevices([device]);
      if (!mounted) return;
      if (count == 0) {
        setState(() {
          _importing = false;
          _error = l10n.zeppLifeImportNoDevices;
        });
        return;
      }
      Navigator.of(context).pop(device.name.isEmpty ? device.model : device.name);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _error = localizedErrorMessage(l10n, error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final signedIn = ref.watch(hostAccountsProvider).amazfit.isSignedIn;
    final devices = _devices;
    return AlertDialog(
      title: Text(l10n.zeppLifeImportTitle),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: 460,
          maxWidth: 460,
          maxHeight: MediaQuery.sizeOf(context).height * 0.6,
        ),
        child: _loading
            ? const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              )
            : !signedIn
            ? SingleChildScrollView(
                child: Text(l10n.zeppLifeImportSignInRequired),
              )
            : devices == null
            ? SingleChildScrollView(
                child: Text(
                  _error ?? l10n.zeppLifeImportSignInRequired,
                  style: _error == null
                      ? null
                      : TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                ),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (devices.isNotEmpty)
                    Text(l10n.settingsWearableLogFound(devices.length)),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  if (devices.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: devices.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final device = devices[index];
                          return InkWell(
                            onTap: _importing
                                ? null
                                : () => _import(device),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    device.name.isEmpty
                                        ? device.model
                                        : device.name,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    [
                                      if (device.model.isNotEmpty)
                                        device.model,
                                      device.mac,
                                    ].join('\n'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: _loading || _importing
              ? null
              : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        if (!signedIn && !_loading)
          FilledButton(
            onPressed: _importing ? null : _signIn,
            child: Text(l10n.zeppLifeImportSignIn),
          )
        else if (signedIn)
          FilledButton(
            style: const ButtonStyle(elevation: WidgetStatePropertyAll(0)),
            onPressed: _loading || _importing ? null : _load,
            child: Text(l10n.refresh),
          ),
      ],
    );
  }
}
