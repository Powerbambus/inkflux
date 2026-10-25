// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import '../document.dart';
import '../elements.dart';
import '../loader.dart';
import '../notices.dart';
import 'command_history.dart';
import 'commands.dart';
import 'editable_page.dart';
import 'ink_geometry.dart';
import 'ink_to_onf.dart';

// SPEC-AMBIGUITY: Section 10.5 covers readers only (SPEC-FINDINGS F32). A page
// whose data the reader skipped is not rewritten, so nothing is lost.
/// Sections of format warnings that mean the reader skipped or changed
/// something in `strokes.bin` that a rewrite would lose.
const _dataLossSections = {'7.2', '10.5.2', '7.4.2', '7.9.3'};

/// The bytes of a new file and what they contain, from
/// [NoteEditor.prepareSave].
final class SavePlan {
  const SavePlan({
    required this.bytes,
    required this.pageRevisions,
    required this.pageIds,
  });

  /// The complete new file.
  final Uint8List bytes;

  /// The revision of every page when the file was made (see
  /// [NoteEditor.markSaved]).
  final List<int> pageRevisions;

  /// The pages that were written.
  final List<String> pageIds;
}

/// A note open for editing: the pages with their ink, the undo history, and
/// the way back to a file.
///
/// Saving keeps everything the editor does not touch: only the
/// `strokes.bin` of changed pages (and `modified_at`) are rewritten, the
/// rest of the file is copied as it was (see `patchOnf`).
///
/// A page is editable only if it can be written back without losing data;
/// for the others [EditablePage.readOnlyReason] says why. Nothing is ever
/// silently dropped.
class NoteEditor {
  NoteEditor(this.document, Uint8List originalBytes)
    : _bytes = originalBytes,
      pages = _buildPages(document),
      history = CommandHistory() {
    _revision = List.filled(pages.length, 0);
    _saved = List.filled(pages.length, 0);
  }

  /// The note as it was loaded. Its pages are not updated by edits; use
  /// [pages].
  final Document document;
  final List<EditablePage> pages;
  final CommandHistory history;

  Uint8List _bytes;
  late final List<int> _revision;
  late final List<int> _saved;
  final _changes = StreamController<EditChange>.broadcast(sync: true);

  /// Called after every edit, undo and redo, once per changed area.
  Stream<EditChange> get changes => _changes.stream;

  static List<EditablePage> _buildPages(Document doc) {
    final newer = _isNewerMajor(doc.formatVersion);
    final lossy = <String>{
      for (final n in doc.notices)
        if (n is FormatWarningNotice &&
            _dataLossSections.contains(n.section) &&
            n.pageId != null)
          n.pageId!,
    };
    return [
      for (var i = 0; i < doc.pages.length; i++)
        EditablePage(
          index: i,
          id: doc.pages[i].id,
          content: doc.pages[i].content,
          readOnlyReason: !doc.pages[i].isReadable
              ? ReadOnlyReason.unreadable
              : newer
              ? ReadOnlyReason.newerVersion
              : lossy.contains(doc.pages[i].id)
              ? ReadOnlyReason.keepsDataItCannotWrite
              : null,
        ),
    ];
  }

  static bool _isNewerMajor(String version) =>
      int.parse(version.split('.').first) >
      int.parse(supportedFormatVersion.split('.').first);

  /// The file as it was last loaded or saved.
  Uint8List get currentBytes => _bytes;

  bool get canUndo => history.canUndo;
  bool get canRedo => history.canRedo;

  /// True if any page has changes that are not saved.
  bool get hasUnsavedChanges {
    for (var i = 0; i < pages.length; i++) {
      if (_revision[i] != _saved[i]) return true;
    }
    return false;
  }

  /// Whether at least one page can be edited.
  bool get hasEditablePages => pages.any((p) => p.isEditable);

  void _emit(List<EditChange> changes) {
    for (final c in changes) {
      _revision[c.pageIndex]++;
      _changes.add(c);
    }
  }

  List<EditCommand>? _group;
  String _groupLabel = '';

  /// Starts collecting edits into one undo step (one eraser drag). Edits are
  /// applied at once; [endGroup] records them together.
  void beginGroup(String label) {
    if (_group != null) throw StateError('a group is already open');
    _group = [];
    _groupLabel = label;
  }

  /// Ends the group. Does nothing to the history if the group is empty.
  void endGroup() {
    final group = _group;
    if (group == null) throw StateError('no group is open');
    _group = null;
    if (group.isEmpty) return;
    history.record(
      group.length == 1 ? group.single : CompositeCommand(_groupLabel, group),
    );
  }

  void _record(EditCommand command) {
    final group = _group;
    if (group != null) {
      group.add(command);
    } else {
      history.record(command);
    }
  }

  void _checkEditable(int pageIndex) {
    if (!pages[pageIndex].isEditable) {
      throw StateError('page $pageIndex is read-only');
    }
  }

  /// Adds [ink] on top of [pageIndex] and records it for undo.
  void addInk(int pageIndex, Ink ink) {
    _checkEditable(pageIndex);
    final command = AddInk(pageIndex, pages[pageIndex].topLayer, ink);
    _emit(command.apply(pages));
    _record(command);
  }

  /// Removes [targets] from [pageIndex] as one step (the eraser). Ink that is
  /// not on the page is ignored. Returns how many were removed.
  int eraseInk(int pageIndex, Iterable<Ink> targets) {
    _checkEditable(pageIndex);
    final wanted = Set<Ink>.identity()..addAll(targets);
    final items = <({int layer, int position, Ink ink})>[];
    for (final layer in pages[pageIndex].layers) {
      for (var i = 0; i < layer.ink.length; i++) {
        if (wanted.contains(layer.ink[i])) {
          items.add((layer: layer.number, position: i, ink: layer.ink[i]));
        }
      }
    }
    if (items.isEmpty) return 0;
    final command = RemoveInk(pageIndex, items);
    _emit(command.apply(pages));
    _record(command);
    return items.length;
  }

  /// The ink of [pageIndex] within [radius] of ([x], [y]), top-most first.
  List<Ink> inkAt(int pageIndex, double x, double y, double radius) {
    final hits = <Ink>[];
    for (final layer in pages[pageIndex].layers.reversed) {
      for (final ink in layer.ink.reversed) {
        if (ink.hitTest(x, y, radius)) hits.add(ink);
      }
    }
    return hits;
  }

  /// Takes back the last step. Returns false if there is none.
  bool undo() {
    final c = history.popUndo();
    if (c == null) return false;
    _emit(c.revert(pages));
    return true;
  }

  /// Does the last undone step again. Returns false if there is none.
  bool redo() {
    final c = history.popRedo();
    if (c == null) return false;
    _emit(c.apply(pages));
    return true;
  }

  /// Makes the bytes of the file with all unsaved changes, or null if there
  /// are none. The caller writes them (with the version token it read) and
  /// then calls [markSaved].
  ///
  /// Throws [OnfFormatException] if the result would not be a valid file;
  /// then nothing is written.
  SavePlan? prepareSave({DateTime? now}) {
    if (!hasUnsavedChanges) return null;
    final revisions = List.of(_revision);
    final replacements = <String, Uint8List>{};
    final ids = <String>[];
    for (var i = 0; i < pages.length; i++) {
      if (_revision[i] == _saved[i]) continue;
      replacements['pages/${pages[i].id}/strokes.bin'] = encodePageStrokes(
        pages[i],
      );
      ids.add(pages[i].id);
    }
    final bytes = patchOnf(
      _bytes,
      modifiedAt: (now ?? DateTime.now()).toUtc(),
      replacements: replacements,
      // SPEC-AMBIGUITY: the spec does not say what a writer does with the
      // thumbnail of a page it changed (SPEC-FINDINGS F30). It is removed.
      dropThumbnail: true,
    );
    return SavePlan(bytes: bytes, pageRevisions: revisions, pageIds: ids);
  }

  /// Records that [plan] is now in the storage. Changes made after
  /// [prepareSave] stay unsaved.
  void markSaved(SavePlan plan) {
    _bytes = plan.bytes;
    for (var i = 0; i < pages.length; i++) {
      _saved[i] = plan.pageRevisions[i];
    }
  }

  /// Replaces the bytes that later saves patch (after another program changed
  /// the file and the user chose to keep these edits on top of it).
  void rebase(Uint8List bytes) => _bytes = bytes;

  void dispose() => unawaited(_changes.close());
}
