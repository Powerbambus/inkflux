// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import '../document.dart';
import '../elements.dart';
import '../loader.dart';
import '../notices.dart';
import '../page.dart';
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
  SavePlan({
    required this.bytes,
    required this.pageRevisions,
    required this.pages,
    required this.layoutRevision,
    required this.structural,
    required this.pageIds,
  });

  /// The complete new file.
  final Uint8List bytes;

  /// The revision of every page when the file was made (see
  /// [NoteEditor.markSaved]).
  final Map<EditablePage, int> pageRevisions;

  /// The pages of the file, in order.
  final List<EditablePage> pages;
  final int layoutRevision;

  /// The file has other pages or another order than before.
  final bool structural;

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
      _newerMajor = _isNewerMajor(document.formatVersion),
      history = CommandHistory();

  /// The note as it was loaded. Its pages are not updated by edits; use
  /// [pages].
  final Document document;
  final List<EditablePage> pages;
  final CommandHistory history;

  Uint8List _bytes;
  final bool _newerMajor;
  int _layoutRevision = 0;
  int _savedLayout = 0;
  final _changes = StreamController<EditChange>.broadcast(sync: true);
  final _structure = StreamController<void>.broadcast(sync: true);

  /// Called after every edit, undo and redo, once per changed area.
  Stream<EditChange> get changes => _changes.stream;

  /// Called when pages were added, removed or moved (also by undo and redo).
  Stream<void> get structure => _structure.stream;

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
          sourceId: doc.pages[i].id,
          unreadable: switch (doc.pages[i].state) {
            final PageUnreadable u => u,
            _ => null,
          },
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
  bool get hasUnsavedChanges =>
      _layoutRevision != _savedLayout ||
      pages.any((p) => p.revision != p.savedRevision);

  /// Whether at least one page can be edited.
  bool get hasEditablePages => pages.any((p) => p.isEditable);

  void _emit(List<EditChange> changes) {
    for (final c in changes) {
      pages[c.pageIndex].revision++;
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

  /// The ink of [pageIndex] that a lasso around [polygon] (coord units)
  /// holds: the elements with at least half of their points inside.
  List<Ink> inkInPolygon(int pageIndex, List<(double, double)> polygon) {
    if (polygon.length < 3) return const [];
    final hits = <Ink>[];
    for (final layer in pages[pageIndex].layers) {
      for (final ink in layer.ink) {
        var inside = 0;
        var total = 0;
        for (final (x, y) in ink.samplePoints) {
          total++;
          if (polygonContains(polygon, x, y)) inside++;
        }
        if (total > 0 && inside * 2 >= total) hits.add(ink);
      }
    }
    return hits;
  }

  /// Moves [targets] on [pageIndex] by ([dx], [dy]) coord units and records
  /// it for undo; returns the moved elements (copies: the ones in [targets]
  /// are no longer on the page). Ink that is not on the page is ignored.
  ///
  /// Within a group, moving the same elements again merges into the move
  /// before it, so a drag is one small command, not one per pointer event.
  List<Ink> moveInk(int pageIndex, Iterable<Ink> targets, int dx, int dy) {
    _checkEditable(pageIndex);
    final wanted = Set<Ink>.identity()..addAll(targets);
    final items = <({int layer, int position, Ink before, Ink after})>[];
    for (final layer in pages[pageIndex].layers) {
      for (var i = 0; i < layer.ink.length; i++) {
        final ink = layer.ink[i];
        if (wanted.contains(ink)) {
          items.add((
            layer: layer.number,
            position: i,
            before: ink,
            after: ink.translated(dx, dy),
          ));
        }
      }
    }
    if (items.isEmpty) return const [];
    if (dx == 0 && dy == 0) return [for (final i in items) i.before];
    final group = _group;
    if (group != null && group.isNotEmpty && group.last is MoveInk) {
      final last = group.last as MoveInk;
      final byAfter = {for (final m in last.items) m.after: m};
      if (last.pageIndex == pageIndex &&
          last.items.length == items.length &&
          items.every((m) => byAfter.containsKey(m.before))) {
        // Same elements: one move from where they were at the start.
        final merged = MoveInk(pageIndex, [
          for (final m in items)
            (
              layer: m.layer,
              position: m.position,
              before: byAfter[m.before]!.before,
              after: m.after,
            ),
        ]);
        group[group.length - 1] = merged;
        // The area of the last step has to be drawn again as well.
        _emit([...MoveInk(pageIndex, items).apply(pages)]);
        return [for (final m in items) m.after];
      }
    }
    final command = MoveInk(pageIndex, items);
    _emit(command.apply(pages));
    _record(command);
    return [for (final m in items) m.after];
  }

  // --- pages ---------------------------------------------------------------

  /// Whether pages can be added, removed and moved. Not for a file of a
  /// newer major version, whose structure is not known.
  bool get canChangePages => !_newerMajor;

  void _checkPagesChangeable() {
    if (!canChangePages) {
      throw StateError('the pages of this file cannot be changed');
    }
  }

  void _structureChanged() {
    _layoutRevision++;
    _structure.add(null);
  }

  void _applyStructure(EditCommand command) {
    _emit(command.apply(pages));
    _record(command);
    _structureChanged();
  }

  Map<String, Object?>? _metaOf(EditablePage page) {
    if (page.newMeta != null) return page.newMeta;
    final id = page.sourceId;
    return id == null ? null : readPageMeta(_bytes, id);
  }

  /// Adds an empty page at [at] (default: at the end) with the size and
  /// background of the page [like] (default: the one before it). Returns the
  /// index of the new page.
  int addPage({int? at, int? like}) {
    _checkPagesChangeable();
    final index = (at ?? pages.length).clamp(0, pages.length);
    final ref =
        pages[(like ?? (index > 0 ? index - 1 : 0)).clamp(0, pages.length - 1)];
    final refMeta = _metaOf(ref);
    final c = ref.content;
    final background = refMeta?['background'];
    final PageContent content;
    final Map<String, Object?> meta;
    if (c != null && refMeta != null && background is Map) {
      content = PageContent(
        width: c.width,
        height: c.height,
        background: c.background,
        layers: const [],
      );
      meta = {
        'width': c.width,
        'height': c.height,
        'background': jsonDecode(jsonEncode(background)),
        'text_objects': <Object?>[],
        'assets': <Object?>[],
      };
    } else {
      // SPEC-AMBIGUITY: the spec has no default page; A4 portrait with a
      // white blank surface is used when no page can serve as a model.
      content = PageContent(
        width: 21000,
        height: 29700,
        background: const PageBackground(
          kind: BackgroundKind.blank,
          surfaceColor: InkColor.white,
        ),
        layers: const [],
      );
      meta = {
        'width': 21000,
        'height': 29700,
        'background': {'type': 'blank', 'color': '#FFFFFFFF'},
        'text_objects': <Object?>[],
        'assets': <Object?>[],
      };
    }
    final page = EditablePage(
      newMeta: meta,
      content: content,
      readOnlyReason: null,
    );
    _applyStructure(AddPage(index, page));
    return index;
  }

  /// Puts a copy of the page [index] after it. Returns the index of the copy.
  int duplicatePage(int index) {
    _checkPagesChangeable();
    final source = pages[index];
    final meta = _metaOf(source);
    if (!source.isEditable || meta == null) {
      throw StateError('page $index cannot be copied');
    }
    final copy = EditablePage.copyOf(
      source,
      jsonDecode(jsonEncode(meta)) as Map<String, Object?>,
    );
    _applyStructure(AddPage(index + 1, copy));
    return index + 1;
  }

  /// Removes the pages at [indexes] as one step. A note keeps at least one
  /// page.
  void removePages(Iterable<int> indexes) {
    _checkPagesChangeable();
    final sorted = indexes.toSet().toList()..sort();
    if (sorted.isEmpty) return;
    if (sorted.length >= pages.length) {
      throw StateError('a note needs at least one page');
    }
    _applyStructure(
      RemovePages([for (final i in sorted) (index: i, page: pages[i])]),
    );
  }

  /// Moves the page at [from] so that it ends up at [to].
  void movePage(int from, int to) {
    _checkPagesChangeable();
    if (from == to) return;
    _applyStructure(MovePage(from, to));
  }

  /// Takes back the last step. Returns false if there is none.
  bool undo() {
    final c = history.popUndo();
    if (c == null) return false;
    _emit(c.revert(pages));
    if (c.changesPages) _structureChanged();
    return true;
  }

  /// Does the last undone step again. Returns false if there is none.
  bool redo() {
    final c = history.popRedo();
    if (c == null) return false;
    _emit(c.apply(pages));
    if (c.changesPages) _structureChanged();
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
    final time = (now ?? DateTime.now()).toUtc();
    final revisions = Map<EditablePage, int>.identity();
    for (final p in pages) {
      revisions[p] = p.revision;
    }
    final structural = _layoutRevision != _savedLayout;
    final ids = <String>[];
    final Uint8List bytes;
    if (structural) {
      final sources = <PageSource>[];
      for (final p in pages) {
        final dirty = p.revision != p.savedRevision;
        if (p.sourceId == null) {
          sources.add(
            PageSource.created(meta: p.newMeta!, strokes: encodePageStrokes(p)),
          );
          ids.add(p.id);
        } else if (p.isEditable && dirty) {
          sources.add(
            PageSource.existing(p.sourceId!, strokes: encodePageStrokes(p)),
          );
          ids.add(p.id);
        } else {
          sources.add(PageSource.existing(p.sourceId!));
        }
      }
      bytes = restructureOnf(_bytes, modifiedAt: time, pages: sources);
    } else {
      final replacements = <String, Uint8List>{};
      for (final p in pages) {
        if (p.revision == p.savedRevision) continue;
        replacements['pages/${p.sourceId}/strokes.bin'] = encodePageStrokes(p);
        ids.add(p.id);
      }
      bytes = patchOnf(
        _bytes,
        modifiedAt: time,
        replacements: replacements,
        // SPEC-AMBIGUITY: the spec does not say what a writer does with the
        // thumbnail of a page it changed (SPEC-FINDINGS F30). It is removed.
        dropThumbnail: true,
      );
    }
    return SavePlan(
      bytes: bytes,
      pageRevisions: revisions,
      pages: List.of(pages),
      layoutRevision: _layoutRevision,
      structural: structural,
      pageIds: ids,
    );
  }

  /// Records that [plan] is now in the storage. Changes made after
  /// [prepareSave] stay unsaved.
  void markSaved(SavePlan plan) {
    _bytes = plan.bytes;
    _savedLayout = plan.layoutRevision;
    for (var i = 0; i < plan.pages.length; i++) {
      final p = plan.pages[i];
      p.savedRevision = plan.pageRevisions[p]!;
      if (plan.structural) {
        // The file numbers its pages in order.
        p.sourceId = 'p${(i + 1).toString().padLeft(5, '0')}';
        p.newMeta = null;
      }
    }
  }

  /// Replaces the bytes that later saves patch (after another program changed
  /// the file and the user chose to keep these edits on top of it).
  void rebase(Uint8List bytes) => _bytes = bytes;

  void dispose() {
    unawaited(_changes.close());
    unawaited(_structure.close());
  }
}
