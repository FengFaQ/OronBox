import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/app/utils/error_localization.dart';
import 'package:oronbox/src/app/widgets/app_checkbox_tile.dart';
import 'package:oronbox/src/app/widgets/app_scaffold_messenger.dart';
import 'package:oronbox/src/features/accounts/application/host_accounts.dart';

/// Opens the Huami / Zepp account sign-in dialog and reports whether the user is signed in.
Future<bool> showHuamiAccountLoginDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final rootContext = context;
  final l10n = AppLocalizations.of(context)!;
  final accounts = ref.read(hostAccountsProvider.notifier);
  final credentials = await accounts.rememberedCredentials('amazfit');
  final existing = ref.read(hostAccountsProvider).amazfit;
  var rememberCredentials = credentials['remember'] == true;
  var username = rememberCredentials
      ? credentials['username']?.toString() ?? existing.username ?? ''
      : existing.username ?? '';
  var password = rememberCredentials
      ? credentials['password']?.toString() ?? ''
      : '';
  var running = false;
  var obscurePassword = true;
  var signedIn = existing.isSignedIn;
  String? error;
  if (!context.mounted) return signedIn;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          Future<void> submit() async {
            final normalizedUsername = username.trim();
            if (normalizedUsername.isEmpty || password.isEmpty) {
              setState(() {
                error = l10n.settingsHuamiAccountMissingCredentials;
              });
              return;
            }
            setState(() {
              running = true;
              error = null;
            });
            try {
              await ref
                  .read(hostAccountsProvider.notifier)
                  .loginAmazfit(
                    username: normalizedUsername,
                    password: password,
                  );
              await accounts.saveCredentials(
                provider: 'amazfit',
                remember: rememberCredentials,
                username: normalizedUsername,
                password: password,
              );
              signedIn = true;
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
              if (rootContext.mounted) {
                appScaffoldMessengerOf(rootContext).showSnackBar(
                  SnackBar(content: Text(l10n.settingsHuamiAccountSignedIn)),
                );
              }
            } catch (e) {
              setState(() {
                running = false;
                error = localizedErrorMessage(l10n, e);
              });
            }
          }

          Future<void> signOut() async {
            setState(() {
              running = true;
              error = null;
            });
            await ref.read(hostAccountsProvider.notifier).logout('amazfit');
            await accounts.saveCredentials(
              provider: 'amazfit',
              remember: false,
              username: '',
              password: '',
            );
            signedIn = false;
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop();
            }
          }

          return AlertDialog(
            title: Text(l10n.settingsHuamiAccountLoginTitle),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    initialValue: username,
                    onChanged: (value) => username = value,
                    enabled: !running,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: l10n.settingsHuamiAccountUsername,
                      prefixIcon: const Icon(Icons.account_circle_outlined),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    initialValue: password,
                    onChanged: (value) => password = value,
                    enabled: !running,
                    obscureText: obscurePassword,
                    decoration: InputDecoration(
                      labelText: l10n.settingsHuamiAccountPassword,
                      prefixIcon: const Icon(Icons.lock_outline),
                      suffixIcon: IconButton(
                        onPressed: running
                            ? null
                            : () {
                                setState(() {
                                  obscurePassword = !obscurePassword;
                                });
                              },
                        icon: Icon(
                          obscurePassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                    onFieldSubmitted: (_) {
                      if (!running) submit();
                    },
                  ),
                  const SizedBox(height: 8),
                  AppCheckboxTile(
                    value: rememberCredentials,
                    onChanged: running
                        ? null
                        : (value) {
                            setState(() {
                              rememberCredentials = value ?? false;
                            });
                          },
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(l10n.settingsHuamiAccountRememberCredentials),
                  ),
                  if (running) ...[
                    const SizedBox(height: 20),
                    const LinearProgressIndicator(),
                  ],
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              if (existing.isSignedIn)
                TextButton(
                  onPressed: running ? null : signOut,
                  child: Text(l10n.bandBbsLogout),
                ),
              TextButton(
                onPressed: running
                    ? null
                    : () {
                        Navigator.of(dialogContext).pop();
                      },
                child: Text(l10n.settingsCancel),
              ),
              FilledButton(
                onPressed: running ? null : submit,
                child: Text(l10n.settingsHuamiAccountLoginAndSave),
              ),
            ],
          );
        },
      );
    },
  );
  return signedIn;
}
