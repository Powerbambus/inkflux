// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../settings/sync_interfaces.dart';

/// Runs [action]. A stub that is not written yet says so in a snack bar
/// instead of failing. Returns null in that case.
Future<T?> runOrNotAvailable<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final message = AppLocalizations.of(context).notAvailableYet;
  try {
    return await action();
  } on UnimplementedError {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    return null;
  }
}

/// Asks before the storage is switched. Only the dialog and the call of
/// [StorageServices.switcher] are here; what a switch does is not.
Future<void> confirmStorageSwitch(
  BuildContext context,
  StorageMode target,
  StorageServices services,
) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.switchStorageTitle),
      content: Text(
        target == StorageMode.nextcloud
            ? l10n.switchToNextcloudBody
            : l10n.switchToDeviceBody,
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.switchStorageConfirm),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  await runOrNotAvailable(context, () => services.switcher.switchTo(target));
}

/// A text setting that is saved when the field is submitted or loses focus.
class SettingTextField extends StatefulWidget {
  const SettingTextField({
    super.key,
    required this.label,
    required this.value,
    required this.onCommit,
    this.helper,
    this.obscure = false,
    this.keyboardType,
  });

  final String label;
  final String value;
  final ValueChanged<String> onCommit;
  final String? helper;
  final bool obscure;
  final TextInputType? keyboardType;

  @override
  State<SettingTextField> createState() => _SettingTextFieldState();
}

class _SettingTextFieldState extends State<SettingTextField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.value,
  );
  late final FocusNode _focus = FocusNode()..addListener(_onFocus);

  void _onFocus() {
    if (!_focus.hasFocus) _commit();
  }

  void _commit() {
    if (_controller.text != widget.value) widget.onCommit(_controller.text);
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _controller,
    focusNode: _focus,
    obscureText: widget.obscure,
    enableSuggestions: !widget.obscure,
    autocorrect: false,
    keyboardType: widget.keyboardType,
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.helper,
      helperMaxLines: 2,
    ),
    onSubmitted: (_) => _commit(),
  );
}

/// The Nextcloud fields and actions of the storage settings.
class NextcloudFields extends StatefulWidget {
  const NextcloudFields({
    super.key,
    required this.settings,
    required this.services,
  });

  final SettingsController settings;
  final StorageServices services;

  @override
  State<NextcloudFields> createState() => _NextcloudFieldsState();
}

class _NextcloudFieldsState extends State<NextcloudFields> {
  final _password = TextEditingController();

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  void _update(NextcloudSettings Function(NextcloudSettings) change) =>
      widget.settings.update((s) => s.copyWith(nextcloud: change(s.nextcloud)));

  Future<void> _savePassword() async {
    final password = _password.text;
    if (password.isEmpty) return;
    // The password goes to the credential store and nowhere else.
    final saved = await runOrNotAvailable(context, () async {
      await widget.services.credentials.writeAppPassword(password);
      return true;
    });
    if (saved == true) _password.clear();
  }

  Future<void> _testConnection() async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final result = await runOrNotAvailable(context, () async {
      final password = await widget.services.credentials.readAppPassword();
      return widget.services.connection.test(
        widget.settings.value.nextcloud,
        password ?? '',
      );
    });
    if (result == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(switch (result) {
            ConnectionResult.ok => l10n.connectionOk,
            ConnectionResult.unreachable => l10n.connectionUnreachable,
            ConnectionResult.unauthorized => l10n.connectionUnauthorized,
            ConnectionResult.notNextcloud => l10n.connectionNotNextcloud,
          }),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final n = widget.settings.value.nextcloud;
    const gap = SizedBox(height: 14);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingTextField(
          label: l10n.nextcloudServerUrl,
          value: n.serverUrl,
          keyboardType: TextInputType.url,
          onCommit: (v) => _update((c) => c.copyWith(serverUrl: v.trim())),
        ),
        gap,
        SettingTextField(
          label: l10n.nextcloudUsername,
          value: n.username,
          onCommit: (v) => _update((c) => c.copyWith(username: v.trim())),
        ),
        gap,
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: _password,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: l10n.nextcloudAppPassword,
                  helperText: l10n.nextcloudAppPasswordHelp,
                  helperMaxLines: 2,
                ),
                onSubmitted: (_) => _savePassword(),
              ),
            ),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: OutlinedButton(
                onPressed: _savePassword,
                child: Text(l10n.nextcloudSavePassword),
              ),
            ),
          ],
        ),
        gap,
        SettingTextField(
          label: l10n.nextcloudBaseFolder,
          value: n.baseFolder,
          onCommit: (v) => _update((c) => c.copyWith(baseFolder: v.trim())),
        ),
        gap,
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: _testConnection,
            child: Text(l10n.testConnection),
          ),
        ),
      ],
    );
  }
}
