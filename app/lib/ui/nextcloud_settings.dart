// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../theme/ink_tokens.dart';
import '../settings/sync_interfaces.dart';
import 'nextcloud_folder_picker.dart';

/// Runs [action]. A stub that is not written yet says so in a snack bar
/// instead of failing. Returns null in that case.
Future<T?> runOrNotAvailable<T>(
  BuildContext context,
  Future<T> Function() action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final l10n = AppLocalizations.of(context);
  void say(String message) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
  try {
    return await action();
  } on UnimplementedError {
    say(l10n.notAvailableYet);
    return null;
  } on StorageActionException catch (e) {
    say(actionProblemMessage(l10n, e.problem));
    return null;
  } on Object catch (e, stack) {
    // Never fail silently: the user sees the cause and the console has the
    // stack trace.
    debugPrint('storage action failed: $e\n$stack');
    say(l10n.actionFailed(e.toString()));
    return null;
  }
}

/// The sentence for a storage action that did not happen.
String actionProblemMessage(AppLocalizations l10n, ActionProblem problem) =>
    switch (problem) {
      ActionProblem.incomplete => l10n.actionIncomplete,
      ActionProblem.unreachable => l10n.connectionUnreachable,
      ActionProblem.unauthorized => l10n.connectionUnauthorized,
      ActionProblem.notNextcloud => l10n.connectionNotNextcloud,
      ActionProblem.unsynced => l10n.actionUnsynced,
      ActionProblem.folderMissing => l10n.actionFolderMissing,
    };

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
    this.showUseButton = true,
  });

  final SettingsController settings;
  final StorageServices services;

  /// The "Use Nextcloud" button; the first-run screen has its own Continue.
  final bool showUseButton;

  @override
  State<NextcloudFields> createState() => NextcloudFieldsState();
}

class NextcloudFieldsState extends State<NextcloudFields> {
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

  /// Commits what is being typed: the focused field and a password that was
  /// typed but not saved yet. Call before an action that reads the settings.
  Future<void> flush() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await Future<void>.delayed(Duration.zero); // focus listeners run
    if (mounted) await _savePassword();
  }

  Future<void> _chooseFolders() async {
    await flush();
    if (!mounted) return;
    final picked = await showFolderPicker(
      context,
      remote: widget.services.remoteFolders,
      initial: widget.settings.value.nextcloud.folders,
    );
    if (picked != null) _update((c) => c.copyWith(folders: picked));
  }

  Future<void> _apply() async {
    await flush();
    if (!mounted) return;
    await runOrNotAvailable(
      context,
      () => widget.services.switcher.switchTo(StorageMode.nextcloud),
    );
  }

  Future<void> _testConnection() async {
    await flush();
    if (!mounted) return;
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.settings,
    builder: (context, _) => _buildFields(context),
  );

  Widget _buildFields(BuildContext context) {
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
        for (final scope in NextcloudScope.values) ...[
          _ScopeOption(
            scope: scope,
            selected: n.scope == scope,
            onTap: () => _update((c) => c.copyWith(scope: scope)),
          ),
          const SizedBox(height: 8),
        ],
        if (n.scope == NextcloudScope.appFolder) ...[
          gap,
          SettingTextField(
            label: l10n.nextcloudBaseFolder,
            helper: l10n.nextcloudBaseFolderHelp,
            value: n.baseFolder,
            onCommit: (v) => _update((c) => c.copyWith(baseFolder: v.trim())),
          ),
        ],
        if (n.scope == NextcloudScope.selected) ...[
          gap,
          _SelectedFolders(
            folders: n.folders,
            onRemove: (f) =>
                _update((c) => c.copyWith(folders: [...c.folders]..remove(f))),
            onChoose: _chooseFolders,
          ),
        ],
        gap,
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            OutlinedButton(
              onPressed: _testConnection,
              child: Text(l10n.testConnection),
            ),
            if (widget.showUseButton &&
                widget.settings.value.storageMode == StorageMode.nextcloud)
              FilledButton(onPressed: _apply, child: Text(l10n.applyAndSync)),
            // Testing the connection does not choose Nextcloud; this does.
            if (widget.showUseButton &&
                widget.settings.value.storageMode != StorageMode.nextcloud)
              FilledButton(
                onPressed: () async {
                  await flush();
                  if (!context.mounted) return;
                  await confirmStorageSwitch(
                    context,
                    StorageMode.nextcloud,
                    widget.services,
                  );
                },
                child: Text(l10n.useNextcloud),
              ),
          ],
        ),
      ],
    );
  }
}

/// One of the three scopes, as a radio row.
class _ScopeOption extends StatelessWidget {
  const _ScopeOption({
    required this.scope,
    required this.selected,
    required this.onTap,
  });

  final NextcloudScope scope;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final (title, description) = switch (scope) {
      NextcloudScope.root => (l10n.scopeRoot, l10n.scopeRootDesc),
      NextcloudScope.appFolder => (l10n.scopeApp, l10n.scopeAppDesc),
      NextcloudScope.selected => (l10n.scopeSelected, l10n.scopeSelectedDesc),
    };
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? t.accent : t.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected ? Icons.radio_button_checked : Icons.radio_button_off,
                size: 20,
                color: selected ? t.accent : t.borderStrong,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      description,
                      style: TextStyle(fontSize: 13, color: t.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The chosen folders and the button that opens the picker.
class _SelectedFolders extends StatelessWidget {
  const _SelectedFolders({
    required this.folders,
    required this.onRemove,
    required this.onChoose,
  });

  final List<String> folders;
  final ValueChanged<String> onRemove;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (folders.isEmpty)
          Text(l10n.noFoldersChosen, style: TextStyle(color: t.muted))
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final f in folders)
                InputChip(label: Text(f), onDeleted: () => onRemove(f)),
            ],
          ),
        const SizedBox(height: 10),
        OutlinedButton(onPressed: onChoose, child: Text(l10n.chooseFolders)),
      ],
    );
  }
}
