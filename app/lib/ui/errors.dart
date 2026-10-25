// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';

/// A message for the user for a failure of the storage layer. It names the
/// thing that was affected when that helps; it never shows the technical
/// text of the exception.
String storageErrorMessage(
  AppLocalizations l10n,
  StorageException e, {
  String? name,
}) {
  final subject = name ?? _lastSegment(e.path);
  return switch (e) {
    NoSpace() => l10n.errorNoSpace,
    PermissionDenied() => l10n.errorPermission,
    Unavailable() => l10n.errorUnavailable,
    Offline() => l10n.errorOffline,
    StorageConflict() => l10n.errorConflict(subject),
    AlreadyExists() => l10n.errorExists(subject),
    NotFound() => l10n.errorNotFound(subject),
    InvalidPath() => l10n.errorInvalid,
    FolderNotEmpty() => l10n.errorNotEmpty,
  };
}

String _lastSegment(String? path) {
  if (path == null || path.isEmpty) return '';
  return path.split('/').last;
}

/// Shows [e] in a dialog. [onRetry] adds a "Try again" button.
Future<void> showStorageError(
  BuildContext context,
  StorageException e, {
  String? name,
  VoidCallback? onRetry,
}) {
  final l10n = AppLocalizations.of(context);
  final t = context.ink;
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: t.dangerBackground,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Icon(Icons.error_outline, color: t.danger),
      ),
      title: Text(l10n.errorTitle, textAlign: TextAlign.center),
      content: Text(
        storageErrorMessage(l10n, e, name: name),
        textAlign: TextAlign.center,
      ),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.close),
        ),
        if (onRetry != null)
          FilledButton(
            onPressed: () {
              Navigator.of(context).pop();
              onRetry();
            },
            child: Text(l10n.retry),
          ),
      ],
    ),
  );
}

/// Runs a storage action. A [StorageException] is shown to the user and
/// null is returned; the app does not crash. Retrying repeats [action].
Future<T?> runStorageOp<T>(
  BuildContext context,
  Future<T> Function() action, {
  String? name,
}) async {
  try {
    return await action();
  } on StorageException catch (e) {
    if (!context.mounted) return null;
    await showStorageError(
      context,
      e,
      name: name,
      onRetry: e is NoSpace || e is Unavailable || e is Offline
          ? () => runStorageOp(context, action, name: name)
          : null,
    );
    return null;
  }
}
