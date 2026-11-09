// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:onf_format/onf_format.dart';

/// The `origin` tag of the editor's own storage writes.
const editorOrigin = 'inkflux-editor';

enum SaveState {
  /// Everything is in the storage.
  saved,

  /// There are changes; a save is planned.
  unsaved,
  saving,

  /// Another program changed the file; nothing is saved until the user
  /// decides (see [EditorSession.saveAsCopy], [EditorSession.overwrite]).
  conflict,

  /// The last save failed; [EditorSession.error] says why.
  failed,
}

/// A note open for editing in a storage: the editor, and the saving of its
/// changes with the version token of the file.
///
/// Changes are saved a moment after the last one (and on [flush]). A save
/// writes only if the file is still the version this session read
/// (`StorageConflict` otherwise), so a change by another program is never
/// overwritten without the user's decision.
class EditorSession extends ChangeNotifier {
  EditorSession({
    required this.editor,
    required this.storage,
    required this._path,
    required this._token,
    this.autosaveDelay = const Duration(seconds: 2),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    _subscription = editor.changes.listen((_) => _onEdit());
    _structureSubscription = editor.structure.listen((_) => _onEdit());
  }

  final NoteEditor editor;
  final NoteStorage storage;
  final Duration autosaveDelay;
  final DateTime Function() _clock;

  /// Makes the PNG for the thumbnail of the file (the first page), or null if
  /// it cannot be made. Set by the screen, which can draw the pages.
  Future<Uint8List?> Function()? thumbnailMaker;

  StoragePath _path;
  VersionToken _token;
  SaveState _state = SaveState.saved;
  Object? _error;
  bool _fileMissing = false;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  bool _disposed = false;
  late final StreamSubscription<EditChange> _subscription;
  late final StreamSubscription<void> _structureSubscription;

  /// Where the note is stored now (changes after [saveAsCopy]).
  StoragePath get path => _path;

  /// The version of the file that this session last read or wrote.
  VersionToken get token => _token;
  SaveState get state => _state;

  /// The failure behind [SaveState.failed].
  Object? get error => _error;

  /// In [SaveState.conflict]: the file is gone, not changed.
  bool get fileMissing => _fileMissing;

  void _setState(SaveState s) {
    if (_state == s || _disposed) return;
    _state = s;
    notifyListeners();
  }

  void _onEdit() {
    // A conflict stays until it is resolved; edits go on in memory.
    if (_state == SaveState.conflict) return;
    if (_state != SaveState.saving) _setState(SaveState.unsaved);
    _timer?.cancel();
    _timer = Timer(autosaveDelay, () => unawaited(flush()));
  }

  /// Saves now, and returns when the storage has the changes or the save
  /// failed (see [state]). Safe to call at any time.
  Future<void> flush() {
    _timer?.cancel();
    if (_state == SaveState.conflict) return Future.value();
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _saveLoop().whenComplete(() => _running = null);
  }

  /// A new thumbnail if the file needs one and it can be drawn.
  Future<Uint8List?> _thumbnail() async {
    final make = thumbnailMaker;
    if (make == null || !editor.hasUnsavedChanges || !editor.thumbnailStale) {
      return null;
    }
    try {
      return await make();
    } on Object {
      // The thumbnail is optional (Section 4.3); the note is saved without.
      return null;
    }
  }

  Future<void> _saveLoop() async {
    do {
      _again = false;
      final SavePlan? plan;
      final thumbnail = await _thumbnail();
      try {
        plan = editor.prepareSave(now: _clock(), thumbnail: thumbnail);
      } on OnfFormatException catch (e) {
        // Nothing is written: the file stays as it was.
        _error = e;
        _setState(SaveState.failed);
        return;
      }
      if (plan == null) {
        _setState(SaveState.saved);
        return;
      }
      _setState(SaveState.saving);
      try {
        final token = await storage.write(
          _path,
          plan.bytes,
          expected: _token,
          origin: editorOrigin,
        );
        _token = token;
        editor.markSaved(plan);
        _error = null;
      } on StorageConflict catch (e) {
        _fileMissing = e.actual == null;
        _setState(SaveState.conflict);
        return;
      } on StorageException catch (e) {
        _error = e;
        _setState(SaveState.failed);
        return;
      }
      if (_disposed) return;
      _setState(editor.hasUnsavedChanges ? SaveState.unsaved : SaveState.saved);
    } while (_again ||
        (editor.hasUnsavedChanges && _state == SaveState.unsaved));
  }

  /// Keeps the user's version as a new file next to the original (named
  /// `Name (conflict …).onf`) and continues editing that copy. The file that
  /// the other program changed is not touched.
  Future<StoragePath> saveAsCopy() async {
    final plan = editor.prepareSave(
      now: _clock(),
      thumbnail: await _thumbnail(),
    );
    final bytes = plan?.bytes ?? editor.currentBytes;
    final folder = _path.parent ?? StoragePath.root;
    final name = uniqueName(
      await storage.list(folder),
      conflictCopyName(_path.name, _clock()),
    );
    final copy = folder.join(name);
    final token = await storage.write(copy, bytes, origin: editorOrigin);
    _path = copy;
    _token = token;
    if (plan != null) editor.markSaved(plan);
    _error = null;
    _setState(SaveState.saved);
    notifyListeners();
    return copy;
  }

  /// Renames the file to the title [newTitle] (a move within its folder; the
  /// `.onf` extension stays). Pending changes are saved first, so the file
  /// moves with everything. Fails with `AlreadyExists` if the name is taken;
  /// nothing is replaced. Returns false, doing nothing, while the file
  /// cannot be saved (conflict or failure): moving it then would hide the
  /// problem.
  Future<bool> rename(String newTitle) async {
    await flush();
    if (_state != SaveState.saved) return false;
    final folder = _path.parent ?? StoragePath.root;
    final name = fileNameForTitle(newTitle);
    if (name == _path.name) return true;
    final lower = name.toLowerCase();
    for (final e in await storage.list(folder)) {
      if (e.path != _path && e.name.toLowerCase() == lower) {
        throw AlreadyExists(e.path.value);
      }
    }
    final target = folder.join(name);
    await storage.move(_path, target, origin: editorOrigin);
    final entry = await storage.stat(target);
    if (entry == null) throw NotFound(target.value);
    _path = target;
    _token = entry.version;
    notifyListeners();
    return true;
  }

  /// Replaces the file with the user's version, discarding what the other
  /// program wrote. Ask the user first.
  Future<void> overwrite() async {
    final plan = editor.prepareSave(
      now: _clock(),
      thumbnail: await _thumbnail(),
    );
    final bytes = plan?.bytes ?? editor.currentBytes;
    final token = await storage.write(
      _path,
      bytes,
      overwrite: true,
      origin: editorOrigin,
    );
    _token = token;
    if (plan != null) editor.markSaved(plan);
    _error = null;
    _setState(SaveState.saved);
  }

  /// Reads the file as it is now, for opening it again without the edits of
  /// this session.
  Future<Uint8List> readCurrent() async => (await storage.read(_path)).bytes;

  /// Tries again after a failure.
  Future<void> retry() => flush();

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    unawaited(_subscription.cancel());
    unawaited(_structureSubscription.cancel());
    super.dispose();
  }
}
