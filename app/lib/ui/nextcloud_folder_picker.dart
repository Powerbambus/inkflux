// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/sync_interfaces.dart';
import '../theme/ink_tokens.dart';
import 'nextcloud_settings.dart';

/// Lets the user pick folders on the server. Returns the picked paths, or null
/// if cancelled.
///
/// A folder is picked with its checkbox and opened with its arrow. Picking a
/// folder covers everything inside it, so folders inside a picked one are
/// shown as covered and cannot be picked on their own.
Future<List<String>?> showFolderPicker(
  BuildContext context, {
  required RemoteFolders remote,
  required List<String> initial,
}) => showDialog<List<String>>(
  context: context,
  builder: (_) => _FolderPicker(remote: remote, initial: initial),
);

class _FolderPicker extends StatefulWidget {
  const _FolderPicker({required this.remote, required this.initial});

  final RemoteFolders remote;
  final List<String> initial;

  @override
  State<_FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<_FolderPicker> {
  /// Where the picker is, as segments of a path on the server.
  final _here = <String>[];
  late final Set<String> _picked = {...widget.initial};
  List<String>? _names;
  String? _error;

  String get _hereValue => _here.join('/');

  String _child(String name) => [..._here, name].join('/');

  @override
  void initState() {
    super.initState();
    // Not directly: _load reads the localizations, which need the context.
    scheduleMicrotask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _names = null;
      _error = null;
    });
    final l10n = AppLocalizations.of(context);
    try {
      final names = await widget.remote.folders(_hereValue);
      if (mounted) setState(() => _names = names);
    } on StorageActionException catch (e) {
      if (mounted) {
        setState(() => _error = actionProblemMessage(l10n, e.problem));
      }
    } on UnimplementedError {
      if (mounted) setState(() => _error = l10n.notAvailableYet);
    } on Object catch (e) {
      if (mounted) setState(() => _error = l10n.actionFailed(e.toString()));
    }
  }

  void _open(String name) {
    _here.add(name);
    _load();
  }

  void _up() {
    _here.removeLast();
    _load();
  }

  /// The picked folder that contains [path], if any.
  String? _coveredBy(String path) {
    for (final p in _picked) {
      if (path.startsWith('$p/')) return p;
    }
    return null;
  }

  void _toggle(String path) => setState(() {
    if (!_picked.remove(path)) {
      _picked
        ..removeWhere((p) => p.startsWith('$path/'))
        ..add(path);
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final names = _names;
    return AlertDialog(
      title: Text(l10n.folderPickerTitle),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (_here.isNotEmpty)
                  IconButton(
                    tooltip: l10n.folderPickerUp,
                    onPressed: _up,
                    icon: const Icon(Icons.arrow_upward),
                  ),
                Expanded(
                  child: Text(
                    _here.isEmpty ? '/' : '/$_hereValue',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.muted),
                  ),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(
              child: _error != null
                  ? Center(child: Text(_error!, textAlign: TextAlign.center))
                  : names == null
                  ? const Center(child: CircularProgressIndicator())
                  : names.isEmpty
                  ? Center(
                      child: Text(
                        l10n.folderPickerEmpty,
                        style: TextStyle(color: t.muted),
                      ),
                    )
                  : ListView(
                      children: [for (final name in names) _row(l10n, name)],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_picked.toList()..sort()),
          child: Text(l10n.folderPickerDone),
        ),
      ],
    );
  }

  Widget _row(AppLocalizations l10n, String name) {
    final path = _child(name);
    final covered = _coveredBy(path) != null;
    return Row(
      children: [
        Checkbox(
          value: covered || _picked.contains(path),
          onChanged: covered ? null : (_) => _toggle(path),
        ),
        const Icon(Icons.folder_outlined, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        IconButton(
          tooltip: l10n.folderPickerOpen,
          onPressed: () => _open(name),
          icon: const Icon(Icons.chevron_right),
        ),
      ],
    );
  }
}
