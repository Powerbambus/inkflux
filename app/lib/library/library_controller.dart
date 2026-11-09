// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import '../diagnostics/jank_monitor.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:onf_format/onf_format.dart';

import '../settings/app_settings.dart';
import 'new_note.dart';

/// The `origin` tag of the library's own storage calls.
const libraryOrigin = 'inkflux-library';

enum SortMode { modified, name }

/// How many notes and PDF files a folder holds directly.
class FolderCounts {
  const FolderCounts(this.notes, this.pdfs);

  final int notes;
  final int pdfs;
}

/// What the library shows of a note without opening it.
class NoteSummary {
  const NoteSummary({required this.pageCount, this.thumbnail});

  final int pageCount;

  /// `thumbnail.png` of the note, if it has one.
  final Uint8List? thumbnail;
}

/// An imported file is not a readable ONF container.
class ImportInvalid implements Exception {
  const ImportInvalid(this.section, this.message);

  /// The spec section of the violated rule.
  final String section;
  final String message;

  @override
  String toString() => 'ImportInvalid (spec $section): $message';
}

/// Extensions that a file of ours can end up with when another app saves
/// it: Android names a copy of an unknown type `.bin` (and some tools use
/// `.zip` for ZIP files). They are dropped from the name; the content, not
/// the extension, decides whether the file can be imported.
const _strayExtensions = ['.onf', '.bin', '.zip'];

/// The file name for a note imported from a file called [pickedName]: the
/// name without directories and without `.onf` (and `.bin` or `.zip` that
/// other apps add), made safe, plus `.onf`.
String importFileName(String pickedName) {
  var stem = pickedName.split(RegExp(r'[\\/]')).last;
  // At most twice: `Note.onf.bin` has two.
  for (var i = 0; i < 2; i++) {
    final lower = stem.toLowerCase();
    final ext = _strayExtensions.where(lower.endsWith).firstOrNull;
    if (ext == null) break;
    stem = stem.substring(0, stem.length - ext.length);
  }
  return fileNameForTitle(stem);
}

/// The name of an entry as the library shows it: the file name, without the
/// `.onf` extension of notes.
String displayName(StorageEntry e) {
  final n = e.name;
  if (e.kind == EntryKind.note && n.toLowerCase().endsWith(noteExtension)) {
    return n.substring(0, n.length - noteExtension.length);
  }
  return n;
}

bool _isHidden(String name) => name.startsWith('.');

/// The longest note title in characters; the format allows far more, but a
/// title is a short text and the file name is cut anyway.
const maxTitleCharacters = 255;

String _noteTitle(String input) {
  final t = input.trim();
  if (t.isEmpty) return defaultNoteTitle;
  return String.fromCharCodes(t.runes.take(maxTitleCharacters));
}

/// The state and the actions of the library: the current folder, its entries,
/// and what the user can do with them.
///
/// Nothing is overwritten or deleted without the caller having asked the user
/// first: renames and moves fail with `AlreadyExists` instead of replacing,
/// and `delete` is only called after a confirmation in the UI.
class LibraryController extends ChangeNotifier {
  LibraryController({
    required this.storage,
    required this.settings,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now {
    settings.addListener(_onSettings);
  }

  final NoteStorage storage;
  final SettingsController settings;
  final DateTime Function() now;

  StoragePath _folder = StoragePath.root;
  List<StorageEntry> _entries = const [];
  bool _loading = true;
  StorageException? _error;
  SortMode _sort = SortMode.modified;
  StreamSubscription<StorageChange>? _watch;
  Timer? _refreshTimer;
  bool _disposed = false;
  bool _watching = false;
  int _generation = 0;

  final _folderLists = <StoragePath, Future<List<StorageEntry>>>{};
  final _counts = <StoragePath, Future<FolderCounts>>{};
  final _summaries = <String, Future<NoteSummary?>>{};

  StoragePath get folder => _folder;
  bool get loading => _loading;

  /// The failure of the last load, if it failed.
  StorageException? get error => _error;
  SortMode get sort => _sort;

  /// The subfolders of the current folder, hidden ones left out.
  List<StorageEntry> get folders {
    // Folders stay in name order in both sort modes; the sort mode orders
    // the notes.
    final result = [
      for (final e in _entries)
        if (e.isFolder && !_isHidden(e.name)) e,
    ]..sort(_byName);
    return result;
  }

  /// Notes and, if enabled, PDF files of the current folder.
  List<StorageEntry> get files {
    final showPdfs = settings.value.showPdfs;
    final result = [
      for (final e in _entries)
        if (!_isHidden(e.name) &&
            (e.kind == EntryKind.note || (showPdfs && e.kind == EntryKind.pdf)))
          e,
    ];
    result.sort(
      _sort == SortMode.modified
          ? (a, b) {
              final c = b.modified.compareTo(a.modified);
              return c != 0 ? c : _byName(a, b);
            }
          : _byName,
    );
    return result;
  }

  int _byName(StorageEntry a, StorageEntry b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  void setSort(SortMode mode) {
    _sort = mode;
    notifyListeners();
  }

  // --- loading ------------------------------------------------------------

  /// Loads the current folder and starts watching.
  Future<void> start() async {
    await _restoreFolder();
    await _load();
    _updateWatch();
  }

  /// Goes back to the folder that was open last. If it is gone, moved or not
  /// readable, the library starts at the root.
  Future<void> _restoreFolder() async {
    final StoragePath saved;
    try {
      saved = StoragePath.parse(settings.value.lastFolder);
    } on InvalidPath {
      return;
    }
    if (saved.isRoot) return;
    try {
      await storage.list(saved);
      _folder = saved;
    } on StorageException {
      // Stays at the root.
    }
  }

  /// Saves the current folder, so that the next start comes back to it.
  void _remember() {
    if (_folder.value == settings.value.lastFolder) return;
    unawaited(settings.update((s) => s.copyWith(lastFolder: _folder.value)));
  }

  Future<void> openFolder(StoragePath path) async {
    _folder = path;
    _loading = true;
    _error = null;
    notifyListeners();
    await _load();
  }

  Future<void> refresh() async {
    Trace.libraryRefreshes++;
    _invalidate();
    await _load();
  }

  void _invalidate() {
    _folderLists.clear();
    _counts.clear();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    try {
      final entries = await storage.list(_folder);
      if (_disposed || generation != _generation) return;
      _entries = entries;
      _error = null;
      _remember();
    } on NotFound {
      // The folder was removed (for example by another program): go up.
      if (_disposed || generation != _generation) return;
      if (!_folder.isRoot) {
        _folder = _folder.parent!;
        return _load();
      }
      _entries = const [];
      _error = const NotFound('', 'the storage folder is gone');
    } on StorageException catch (e) {
      if (_disposed || generation != _generation) return;
      _error = e;
    }
    _loading = false;
    if (!_disposed) notifyListeners();
  }

  // --- watching -----------------------------------------------------------

  void _onSettings() {
    _updateWatch();
    notifyListeners();
  }

  void _updateWatch() {
    final want =
        storage.capabilities.supportsWatch && settings.value.watchFolder;
    if (want == _watching) return;
    _watching = want;
    if (!want) {
      unawaited(_watch?.cancel());
      _watch = null;
      return;
    }
    _watch = storage
        .watch(StoragePath.root)
        .listen(
          (_) {
            Trace.libraryWatchEvents++;
            _scheduleRefresh();
          },
          onError: (Object e) {
            // A watcher that fails (for example the inotify limit) stops;
            // the library still works and refreshes by hand.
            _watching = false;
          },
        );
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer(const Duration(milliseconds: 150), () {
      if (!_disposed) unawaited(refresh());
    });
  }

  // --- caches for the tree, the picker and the cards ------------------------

  /// The subfolders of [folder] (hidden ones left out), cached until the
  /// next change.
  Future<List<StorageEntry>> subfolders(StoragePath folder) =>
      _folderLists.putIfAbsent(folder, () async {
        final entries = await storage.list(folder);
        return [
          for (final e in entries)
            if (e.isFolder && !_isHidden(e.name)) e,
        ]..sort(_byName);
      });

  Future<FolderCounts> countsOf(StoragePath folder) =>
      _counts.putIfAbsent(folder, () async {
        try {
          final entries = await storage.list(folder);
          return FolderCounts(
            entries.where((e) => e.kind == EntryKind.note).length,
            entries.where((e) => e.kind == EntryKind.pdf).length,
          );
        } on StorageException {
          return const FolderCounts(0, 0);
        }
      });

  /// Page count and thumbnail of [entry]; null if it cannot be read (the
  /// card then shows the name only). Cached by path and version token.
  Future<NoteSummary?> summaryOf(StorageEntry entry) =>
      _summaries.putIfAbsent('${entry.path}|${entry.version.value}', () async {
        try {
          final read = await storage.read(entry.path);
          final s = readOnfSummary(read.bytes);
          return NoteSummary(pageCount: s.pageCount, thumbnail: s.thumbnail);
        } on StorageException {
          return null;
        } on OnfFormatException {
          return null;
        }
      });

  // --- actions ------------------------------------------------------------

  Future<List<StorageEntry>> _entriesOf(StoragePath folder) =>
      storage.list(folder);

  void _ensureFree(
    List<StorageEntry> entries,
    String name, {
    StoragePath? except,
  }) {
    final lower = name.toLowerCase();
    for (final e in entries) {
      if (e.path != except && e.name.toLowerCase() == lower) {
        throw AlreadyExists(e.path.value);
      }
    }
  }

  /// Creates a folder called [name] in the current folder.
  Future<StoragePath> createFolder(
    String name, {
    StoragePath? parentFolder,
  }) async {
    final parent = parentFolder ?? _folder;
    final fileName = fileNameForTitle(name, extension: '');
    _ensureFree(await _entriesOf(parent), fileName);
    final path = parent.isRoot
        ? StoragePath.parse(fileName)
        : parent.join(fileName);
    await storage.createFolder(path, origin: libraryOrigin);
    await refresh();
    return path;
  }

  /// Renames [entry] to the title [newTitle] (a move within its folder).
  /// A file keeps its extension. Fails with `AlreadyExists` if the name is
  /// taken; nothing is replaced.
  Future<StoragePath> rename(StorageEntry entry, String newTitle) async {
    final extension = entry.kind == EntryKind.folder
        ? ''
        : (entry.kind == EntryKind.pdf ? '.pdf' : noteExtension);
    final newName = fileNameForTitle(newTitle, extension: extension);
    final parent = entry.path.parent!;
    _ensureFree(await _entriesOf(parent), newName, except: entry.path);
    final target = parent.isRoot
        ? StoragePath.parse(newName)
        : parent.join(newName);
    if (target == entry.path) return target;
    await storage.move(entry.path, target, origin: libraryOrigin);
    await _movePaperColors(entry.path, target);
    await refresh();
    return target;
  }

  /// Moves [entry] into [destination]. Fails with `AlreadyExists` if the
  /// name is taken there; nothing is replaced.
  Future<StoragePath> move(StorageEntry entry, StoragePath destination) async {
    final target = destination.isRoot
        ? StoragePath.parse(entry.name)
        : destination.join(entry.name);
    if (target == entry.path) return target;
    _ensureFree(await _entriesOf(destination), entry.name);
    await storage.move(entry.path, target, origin: libraryOrigin);
    await _movePaperColors(entry.path, target);
    await refresh();
    return target;
  }

  /// Whether [entry] may be moved into [destination].
  bool canMove(StorageEntry entry, StoragePath destination) {
    if (entry.path.parent == destination) return false;
    if (entry.isFolder && destination.isWithin(entry.path)) return false;
    return true;
  }

  /// Deletes [entry]. Call it only after the user confirmed. A folder with
  /// content is deleted with everything in it.
  Future<void> delete(StorageEntry entry) async {
    if (entry.isFolder) {
      final children = await storage.list(entry.path);
      await storage.deleteFolder(
        entry.path,
        recursive: children.isNotEmpty,
        origin: libraryOrigin,
      );
    } else {
      await storage.deleteFile(entry.path, origin: libraryOrigin);
    }
    await _removePaperColors(entry.path);
    await refresh();
  }

  /// Checks that [bytes] are a readable ONF container (spec Section 12.3.1:
  /// no file-level error) before anything is copied into the library. Pages
  /// are not read: a damaged page only shows as a placeholder when the note
  /// is opened.
  OnfSummary validateImport(Uint8List bytes) {
    try {
      return readOnfSummary(bytes);
    } on OnfFormatException catch (e) {
      throw ImportInvalid(e.issue.section, e.issue.message);
    }
  }

  /// The entries of [folder], for checking names before a write.
  Future<List<StorageEntry>> entriesOf(StoragePath folder) =>
      storage.list(folder);

  /// Whether a file or folder called [name] (compared without regard to
  /// case) is in [entries].
  static bool nameTaken(List<StorageEntry> entries, String name) {
    final lower = name.toLowerCase();
    return entries.any((e) => e.name.toLowerCase() == lower);
  }

  /// Copies [bytes] into [folder] as [fileName]. Fails with
  /// `AlreadyExists` if the name is taken; nothing is replaced.
  Future<StoragePath> importNote(
    Uint8List bytes,
    String fileName, {
    StoragePath? folder,
  }) async {
    final target = folder ?? _folder;
    final path = target.isRoot
        ? StoragePath.parse(fileName)
        : target.join(fileName);
    _ensureFree(await _entriesOf(target), fileName);
    await storage.write(path, bytes, origin: libraryOrigin);
    await refresh();
    return path;
  }

  /// Creates a note in [folder] named after [title] and returns its path.
  /// An existing name is never replaced: a free name is made
  /// (`Name 2.onf`).
  Future<StoragePath> createNote({
    required String title,
    required Paper paper,
    required PaperSize size,
    required bool landscape,
    required PaperColorMode paperColor,
    required StoragePath folder,
  }) async {
    final name = uniqueName(await _entriesOf(folder), fileNameForTitle(title));
    final path = folder.isRoot ? StoragePath.parse(name) : folder.join(name);
    final Uint8List bytes;
    try {
      bytes = buildEmptyNote(
        title: _noteTitle(title),
        paper: paper,
        size: size,
        landscape: landscape,
        now: now(),
      );
    } on OnfFormatException catch (e) {
      // A title or size the format does not allow: a message, not a crash.
      throw InvalidPath(title, e.issue.message);
    }
    await storage.write(path, bytes, origin: libraryOrigin);
    if (paperColor != PaperColorMode.auto) {
      await settings.update(
        (s) =>
            s.copyWith(paperColors: {...s.paperColors, path.value: paperColor}),
      );
    }
    await refresh();
    return path;
  }

  Future<void> _movePaperColors(StoragePath from, StoragePath to) async {
    final colors = settings.value.paperColors;
    final moved = {
      for (final e in colors.entries)
        if (StoragePath.parse(e.key).isWithin(from))
          e.key: StoragePath.parse(e.key).rebase(from, to).value,
    };
    if (moved.isEmpty) return;
    await settings.update((s) {
      final next = Map.of(s.paperColors);
      moved.forEach((oldKey, newKey) {
        next[newKey] = next.remove(oldKey)!;
      });
      return s.copyWith(paperColors: next);
    });
  }

  Future<void> _removePaperColors(StoragePath path) async {
    final keys = [
      for (final k in settings.value.paperColors.keys)
        if (StoragePath.parse(k).isWithin(path)) k,
    ];
    if (keys.isEmpty) return;
    await settings.update((s) {
      final next = Map.of(s.paperColors)
        ..removeWhere((k, _) => keys.contains(k));
      return s.copyWith(paperColors: next);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    settings.removeListener(_onSettings);
    _refreshTimer?.cancel();
    unawaited(_watch?.cancel());
    super.dispose();
  }
}
