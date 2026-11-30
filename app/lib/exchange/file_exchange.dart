// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart' as selector;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_storage/local.dart';

/// A file the user picked to import.
class PickedNote {
  const PickedNote({required this.name, required this.read});

  /// The file name, for example `Lecture.onf`.
  final String name;
  final Future<Uint8List> Function() read;
}

/// A file that another app handed to InkFlux ("open with").
class IncomingNote {
  const IncomingNote({required this.name, required this.read});

  final String name;

  /// Reads the file. The implementation may delete its temporary copy once
  /// this has been called.
  final Future<Uint8List> Function() read;
}

/// What happened when a copy was exported.
enum ExportOutcome {
  /// Written to the place the user chose.
  saved,

  /// Handed to the system share sheet; the app cannot see what the user did.
  shared,

  /// The user cancelled.
  cancelled,
}

/// Moving single files in and out of the app: the system file dialogs and
/// files opened from other apps.
abstract class FileExchange {
  /// Whether [saveCopy] opens the share sheet instead of a "Save as" dialog.
  /// The wording of the UI follows this.
  bool get exportsThroughShareSheet;

  /// Asks the user for one file; null if cancelled.
  Future<PickedNote?> pickNote();

  /// Asks the user for one PDF file; null if cancelled.
  Future<PickedNote?> pickPdf();

  /// Asks the user for one image file; null if cancelled. The content is
  /// checked after the pick, so a file of another kind may come back.
  Future<PickedNote?> pickImage();

  /// Lets the user save a copy of [bytes] under [suggestedName].
  Future<ExportOutcome> saveCopy(String suggestedName, Uint8List bytes);

  /// A file that started the app ("open with"), if any. Asked once.
  Future<IncomingNote?> takeInitialIncoming();

  /// Files that arrive while the app runs.
  Stream<IncomingNote> get incoming;
}

/// The real dialogs. On Android a small platform channel hands files over
/// (see MainActivity.kt); elsewhere `file_selector` is used.
class PlatformFileExchange implements FileExchange {
  PlatformFileExchange() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'incoming') {
          final note = _fromMap(call.arguments);
          if (note != null) _incoming.add(note);
        }
        return null;
      });
    }
  }

  static const _channel = MethodChannel('de.heine_studios.inkflux/exchange');
  final _incoming = StreamController<IncomingNote>.broadcast();

  @override
  bool get exportsThroughShareSheet => Platform.isAndroid;

  @override
  Stream<IncomingNote> get incoming => _incoming.stream;

  /// Android: the system picker through MainActivity. The `file_selector`
  /// plugin copies the file on the main thread, which kills the app for a
  /// provider that downloads on open (Nextcloud). Null if cancelled; throws
  /// a [PlatformException] if the file cannot be read.
  Future<PickedNote?> _pickOnAndroid(List<String> mimeTypes) async {
    final map = await _channel.invokeMethod<Object?>('pickFile', {
      'mimeTypes': mimeTypes,
    });
    if (map is! Map) return null;
    final name = map['name'];
    final path = map['path'];
    if (name is! String || path is! String) return null;
    return PickedNote(name: name, read: () => _readAndDelete(path));
  }

  @override
  Future<PickedNote?> pickNote() async {
    if (Platform.isAndroid) return _pickOnAndroid(const []);
    // Android has no file type for `.onf`, so a filter by extension would
    // hide every file there; all files are offered and the content is
    // checked after the pick.
    final groups = Platform.isAndroid
        ? const <selector.XTypeGroup>[]
        : const [
            selector.XTypeGroup(label: 'ONF, PDF', extensions: ['onf', 'pdf']),
          ];
    final file = await selector.openFile(acceptedTypeGroups: groups);
    if (file == null) return null;
    return PickedNote(name: file.name, read: file.readAsBytes);
  }

  @override
  Future<PickedNote?> pickPdf() async {
    if (Platform.isAndroid) return _pickOnAndroid(const ['application/pdf']);
    final file = await selector.openFile(
      acceptedTypeGroups: const [
        selector.XTypeGroup(
          label: 'PDF',
          extensions: ['pdf'],
          mimeTypes: ['application/pdf'],
          uniformTypeIdentifiers: ['com.adobe.pdf'],
        ),
      ],
    );
    if (file == null) return null;
    return PickedNote(name: file.name, read: file.readAsBytes);
  }

  @override
  Future<PickedNote?> pickImage() async {
    if (Platform.isAndroid) return _pickOnAndroid(const ['image/*']);
    final file = await selector.openFile(
      acceptedTypeGroups: const [
        selector.XTypeGroup(
          label: 'Images',
          extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
          mimeTypes: ['image/*'],
          uniformTypeIdentifiers: ['public.image'],
        ),
      ],
    );
    if (file == null) return null;
    return PickedNote(name: file.name, read: file.readAsBytes);
  }

  @override
  Future<ExportOutcome> saveCopy(String suggestedName, Uint8List bytes) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('shareFile', {
        'name': suggestedName,
        'bytes': bytes,
      });
      return ExportOutcome.shared;
    }
    final location = await selector.getSaveLocation(
      suggestedName: suggestedName,
      acceptedTypeGroups: const [
        selector.XTypeGroup(label: 'ONF', extensions: ['onf']),
      ],
    );
    if (location == null) return ExportOutcome.cancelled;
    // Replacing a file is the user's own choice in the system dialog, which
    // asks for it.
    await writeFileAtomically(location.path, bytes);
    return ExportOutcome.saved;
  }

  @override
  Future<IncomingNote?> takeInitialIncoming() async {
    if (!Platform.isAndroid) return null;
    return _fromMap(await _channel.invokeMethod<Object?>('initialIncoming'));
  }

  IncomingNote? _fromMap(Object? map) {
    if (map is! Map) return null;
    final name = map['name'];
    final path = map['path'];
    if (name is! String || path is! String) return null;
    return IncomingNote(name: name, read: () => _readAndDelete(path));
  }

  Future<Uint8List> _readAndDelete(String path) async {
    final file = File(path);
    try {
      return await file.readAsBytes();
    } finally {
      // The copy was made only for this hand-over.
      try {
        await file.delete();
      } on FileSystemException {
        // Left for the system to clean up with the cache.
      }
    }
  }
}

/// Makes the [FileExchange] available to the widgets of the app.
class ExchangeScope extends InheritedWidget {
  const ExchangeScope({
    super.key,
    required this.exchange,
    required super.child,
  });

  final FileExchange exchange;

  static FileExchange of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ExchangeScope>()!.exchange;

  /// The exchange, or null where there is no [ExchangeScope].
  static FileExchange? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ExchangeScope>()?.exchange;

  @override
  bool updateShouldNotify(ExchangeScope old) => exchange != old.exchange;
}
