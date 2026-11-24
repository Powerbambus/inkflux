// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import '../document.dart';
import '../elements.dart';
import '../loader.dart';
import '../notices.dart';
import '../page.dart';
import 'clip.dart';
import 'command_history.dart';
import 'commands.dart';
import 'editable_page.dart';
import 'ink_geometry.dart';
import 'ink_rotate.dart';
import 'ink_to_onf.dart';
import 'stroke_erase.dart';
import 'text_editing.dart';

// SPEC-AMBIGUITY: Section 10.5 covers readers only (SPEC-FINDINGS F32). A page
// whose data the reader skipped is not rewritten, so nothing is lost.
/// Sections of format warnings that mean the reader skipped or changed
/// something in `strokes.bin` that a rewrite would lose.
const _dataLossSections = {'7.2', '10.5.2', '7.4.2', '7.9.3'};

/// `#RRGGBBAA` (Section 6.3.1).
String _hex(InkColor c) =>
    '#${[c.red, c.green, c.blue, c.alpha].map((v) => v.toRadixString(16).padLeft(2, '0')).join().toUpperCase()}';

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
    this.thumbnail,
    this.thumbnailChanged = false,
    this.addedAssets = const {},
    this.removedAssets = const {},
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

  /// The thumbnail the file has now, if this save replaced it.
  final Uint8List? thumbnail;

  /// This save replaced or removed the thumbnail.
  final bool thumbnailChanged;

  /// Asset files (by archive path) that this file added and dropped.
  final Map<String, Uint8List> addedAssets;
  final Set<String> removedAssets;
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
      history = CommandHistory() {
    _hasThumbnail = document.thumbnail != null;
    _inArchive = document.assets.keys.toSet();
    _everReferenced = _referencedAssets();
  }

  /// The note as it was loaded. Its pages are not updated by edits; use
  /// [pages].
  final Document document;
  final List<EditablePage> pages;
  final CommandHistory history;

  Uint8List _bytes;
  final bool _newerMajor;

  /// Images added in this session by archive path (the file does not have
  /// them until the next save).
  final _addedBytes = <String, Uint8List>{};

  /// The asset files the file has now.
  late Set<String> _inArchive;

  /// The assets that pages referenced when the file was opened or that this
  /// session added; only these are removed from the file when nothing uses
  /// them any more.
  late final Set<String> _everReferenced;
  int _layoutRevision = 0;
  int _savedLayout = 0;
  final _changes = StreamController<EditChange>.broadcast(sync: true);
  final _structure = StreamController<void>.broadcast(sync: true);
  final _layerView = StreamController<int>.broadcast(sync: true);

  /// Called after every edit, undo and redo, once per changed area.
  Stream<EditChange> get changes => _changes.stream;

  /// Called with the page index when the active layer or the layers of a page
  /// changed (not a change to the file by itself).
  Stream<int> get layerView => _layerView.stream;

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

  bool _hasThumbnail = false;

  /// True if the thumbnail of the file (if it has one) no longer shows the
  /// first page, or the file has none: the next save should get a new one
  /// (`prepareSave(thumbnail: …)`).
  bool get thumbnailStale =>
      !_hasThumbnail ||
      _layoutRevision != _savedLayout ||
      (pages.isNotEmpty && pages.first.revision != pages.first.savedRevision);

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

  /// The layer of [pageIndex] that new content goes to.
  int activeLayer(int pageIndex) => pages[pageIndex].activeLayerNumber;

  /// Makes [layer] the layer new ink, text and images of [pageIndex] go to.
  /// The layer need not exist yet.
  void setActiveLayer(int pageIndex, int layer) {
    if (layer < minLayer || layer > maxLayer) {
      throw RangeError.range(layer, minLayer, maxLayer, 'layer');
    }
    final page = pages[pageIndex];
    if (page.activeLayerNumber == layer) return;
    page.activeLayer = layer;
    _layerView.add(pageIndex);
  }

  /// Makes a new, empty layer directly above (or below) the active layer of
  /// [pageIndex] and makes it the active one. The layer exists in the page
  /// (and the file) once something is on it (Section 5.6); until then it is
  /// only the active layer number. If there is no free number
  /// between the neighbours, the layers are renumbered (one undo step).
  int addLayer(int pageIndex, {required bool above}) {
    _checkEditable(pageIndex);
    final page = pages[pageIndex];
    int? free() {
      // Read again after a renumbering: the active layer has a new number.
      final active = page.activeLayerNumber;
      final numbers = [for (final l in page.layers) l.number];
      if (above) {
        final next = numbers.where((n) => n > active).fold(maxLayer + 1, min);
        return next - active >= 2 ? active + (next - active) ~/ 2 : null;
      }
      final prev = numbers.where((n) => n < active).fold(0, max);
      return active - prev >= 2 ? prev + (active - prev) ~/ 2 : null;
    }

    var number = free();
    if (number == null) {
      _renumberEvenly(pageIndex);
      number = free()!;
    }
    page.activeLayer = number;
    _layerView.add(pageIndex);
    return number;
  }

  /// Swaps the layer [layer] of [pageIndex] with its neighbour above (or
  /// below), so that its content is drawn above (or below) the neighbour's.
  /// Returns false if there is no such neighbour.
  bool moveLayer(int pageIndex, int layer, {required bool up}) {
    _checkEditable(pageIndex);
    final layers = pages[pageIndex].layers;
    final i = layers.indexWhere((l) => l.number == layer);
    final j = up ? i + 1 : i - 1;
    if (i < 0 || j < 0 || j >= layers.length) return false;
    final a = layers[i].number;
    final b = layers[j].number;
    final command = RenumberLayers(pageIndex, {a: b, b: a});
    _emit(command.apply(pages));
    _record(command);
    _layerView.add(pageIndex);
    return true;
  }

  /// Spreads the layers of [pageIndex] over the number range so that there
  /// is room between any two of them.
  void _renumberEvenly(int pageIndex) {
    final layers = pages[pageIndex].layers;
    final step = min(1024, (maxLayer ~/ (layers.length + 1)));
    final changes = <int, int>{
      for (var i = 0; i < layers.length; i++)
        if (layers[i].number != (i + 1) * step)
          layers[i].number: (i + 1) * step,
    };
    if (changes.isEmpty) return;
    // Applied from the top (or bottom) so that no number is used twice while
    // the numbers move: the command sets them all at once from a snapshot.
    final command = RenumberLayers(pageIndex, changes);
    _emit(command.apply(pages));
    _record(command);
  }

  /// Adds [ink] to the active layer of [pageIndex] and records it for undo.
  void addInk(int pageIndex, Ink ink) {
    _checkEditable(pageIndex);
    final command = AddInk(pageIndex, pages[pageIndex].activeLayerNumber, ink);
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

  /// Erases the part of the ink of [pageIndex] within [radius] of ([x], [y])
  /// as one step (the partial eraser, spec Section 7.6.1). A stroke is cut:
  /// what remains of it stays in the drawing order as one or more strokes. A
  /// shape cannot keep a partly erased outline, so a touched shape is
  /// deleted. Returns how many elements were changed.
  int eraseInkPartial(int pageIndex, double x, double y, double radius) {
    _checkEditable(pageIndex);
    final page = pages[pageIndex];
    var nextId = page.nextInkId();
    final items = <({int layer, int position, Ink before, List<Ink> after})>[];
    for (final layer in page.layers) {
      for (var i = 0; i < layer.ink.length; i++) {
        final ink = layer.ink[i];
        if (!ink.bounds.inflate(radius).contains(x, y)) continue;
        switch (ink) {
          case Stroke():
            final rest = eraseFromStroke(
              ink,
              x,
              y,
              radius + ink.baseWidth / 2,
              () => nextId++,
            );
            if (rest != null) {
              items.add((
                layer: layer.number,
                position: i,
                before: ink,
                after: rest,
              ));
            }
          case ShapeElement():
            if (ink.hitTest(x, y, radius)) {
              items.add((
                layer: layer.number,
                position: i,
                before: ink,
                after: const <Ink>[],
              ));
            }
        }
      }
    }
    if (items.isEmpty) return 0;
    final command = ReplaceInk(pageIndex, items);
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
    final at = group?.lastIndexWhere((c) => c is MoveInk) ?? -1;
    if (group != null && at >= 0) {
      final last = group[at] as MoveInk;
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
        group[at] = merged;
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

  /// Gives [target] on [pageIndex] the geometry [geometry] and records it for
  /// undo; returns the changed copy (the [target] is no longer on the page),
  /// or null if it is not on the page. Within a group, reshaping the same
  /// shape again merges into the step before it, so a drag is one command.
  ShapeElement? reshapeInk(
    int pageIndex,
    ShapeElement target,
    ShapeGeometry geometry,
  ) {
    final changed = changeInk(
      pageIndex,
      [target],
      (_) => ShapeElement(
        id: target.id,
        tool: target.tool,
        sourceToolType: target.sourceToolType,
        color: target.color,
        baseWidth: target.baseWidth,
        createdAt: target.createdAt,
        geometry: geometry,
      ),
      label: 'Reshape',
    );
    return changed.isEmpty ? null : changed.single as ShapeElement;
  }

  /// Turns [targets] on [pageIndex] clockwise by [angle] (hundredths of a
  /// degree) around ([cx], [cy]) and records it for undo as one step; returns
  /// the turned copies. With [from], each target is turned from the element
  /// with the same id in [from] instead of from its current state, so that a
  /// drag does not add up rounding errors. Pen tilt and azimuth turn with the
  /// ink. Within a group, turning the same elements again merges into the
  /// step before it.
  List<Ink> rotateInk(
    int pageIndex,
    Iterable<Ink> targets,
    int angle,
    double cx,
    double cy, {
    Iterable<Ink>? from,
  }) {
    final origin = {for (final i in from ?? const <Ink>[]) i.id: i};
    return changeInk(
      pageIndex,
      targets,
      (ink) => (origin[ink.id] ?? ink).rotated(angle, cx, cy),
      label: 'Rotate',
    );
  }

  /// Puts the result of [change] in place of each of [targets] on
  /// [pageIndex], at the same position in the drawing order, and records it
  /// for undo as one step called [label]. Returns the changed copies (the
  /// targets are no longer on the page); ink that is not on the page is
  /// ignored. Within a group, changing the copies again with the same label
  /// merges into the step before it, so a drag of a slider is one command.
  List<Ink> changeInk(
    int pageIndex,
    Iterable<Ink> targets,
    Ink Function(Ink) change, {
    required String label,
  }) {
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
            after: change(ink),
          ));
        }
      }
    }
    if (items.isEmpty) return const [];
    final group = _group;
    final at = group?.lastIndexWhere((c) => c is MoveInk) ?? -1;
    if (group != null && at >= 0) {
      final last = group[at] as MoveInk;
      final byAfter = {for (final m in last.items) m.after: m};
      if (last.pageIndex == pageIndex &&
          last.label == label &&
          last.items.length == items.length &&
          items.every((m) => byAfter.containsKey(m.before))) {
        // Same elements: one change from how they were at the start.
        group[at] = MoveInk(pageIndex, [
          for (final m in items)
            (
              layer: m.layer,
              position: m.position,
              before: byAfter[m.before]!.before,
              after: m.after,
            ),
        ], label: label);
        _emit(MoveInk(pageIndex, items).apply(pages));
        return [for (final m in items) m.after];
      }
    }
    final command = MoveInk(pageIndex, items, label: label);
    _emit(command.apply(pages));
    _record(command);
    return [for (final m in items) m.after];
  }

  // --- assets --------------------------------------------------------------

  Set<String> _referencedAssets() => {
    for (final p in pages)
      for (final l in p.layers)
        for (final a in l.assets) a.assetPath,
  };

  /// The content of the asset file [path] (`assets/<hash>.<ext>`), from the
  /// file or from an image added in this session; null if there is none.
  Uint8List? assetBytes(String path) =>
      _addedBytes[path] ?? document.assets[path];

  /// The archive path an embedded file gets: `assets/<sha256>.<extension>`
  /// (Section 9.2.1).
  static String assetPathFor(Uint8List bytes, String extension) =>
      'assets/${sha256Hex(bytes)}.$extension';

  /// Places an image on [pageIndex], on its top layer, above the assets
  /// already there (and below the text and ink of the layer, Section 9.4.1).
  /// [bytes] is the file as it is embedded: PNG, JPEG or WebP, with the
  /// orientation already applied to the pixels (Section 9.2.3). The placement
  /// is [x], [y], [width], [height] in coord units. Returns the new asset.
  AssetElement addImage(
    int pageIndex, {
    required Uint8List bytes,
    required String extension,
    required int pixelWidth,
    required int pixelHeight,
    required int x,
    required int y,
    required int width,
    required int height,
    DateTime? now,
  }) {
    _checkEditable(pageIndex);
    if (!const {'png', 'jpg', 'webp'}.contains(extension)) {
      throw ArgumentError.value(extension, 'extension', 'not an image format');
    }
    if (width < 1 || height < 1) {
      throw ArgumentError('the placement needs a size');
    }
    final page = pages[pageIndex];
    final asset = AssetElement(
      id: page.nextAssetId(),
      hash: sha256Hex(bytes),
      extension: extension,
      kind: AssetKind.image,
      status: AssetUsable(pixelWidth: pixelWidth, pixelHeight: pixelHeight),
      x: x,
      y: y,
      width: width,
      height: height,
      createdAt: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
    if (!_inArchive.contains(asset.assetPath)) {
      _addedBytes[asset.assetPath] = bytes;
    }
    _everReferenced.add(asset.assetPath);
    final command = AddAsset(pageIndex, page.activeLayerNumber, asset);
    _emit(command.apply(pages));
    _record(command);
    return asset;
  }

  /// Adds one page for each page of the PDF file [pdf], from index [at] on
  /// (default: at the end), as one step. A page has the size given by the
  /// entry of [pageSizes] (coord units; the visible area of the PDF page,
  /// Section 9.4.4), a blank white background, and the PDF page placed on
  /// all of it (Section 9.3.2: `pdf_page`, from 1). The file is embedded once,
  /// whatever the number of pages. Returns the index of the first new page.
  /// [background] (default: blank white) is the paper below the PDF page; it
  /// shows where the PDF page is transparent.
  ///
  /// The caller has checked the PDF (Section 9.2.3: it starts with `%PDF-`
  /// and is not encrypted) and knows its page sizes.
  int addPdfPages(
    Uint8List pdf,
    List<({int width, int height})> pageSizes, {
    int? at,
    DateTime? now,
    PageBackground? background,
  }) {
    _checkPagesChangeable();
    if (pageSizes.isEmpty) throw ArgumentError('a PDF has at least one page');
    if (pages.length + pageSizes.length > 99999) {
      throw StateError('a note has at most 99999 pages');
    }
    final first = (at ?? pages.length).clamp(0, pages.length);
    final path = assetPathFor(pdf, 'pdf');
    final hash = sha256Hex(pdf);
    if (!_inArchive.contains(path)) _addedBytes[path] = pdf;
    _everReferenced.add(path);
    final created = (now ?? DateTime.now()).millisecondsSinceEpoch;
    beginGroup('Add PDF');
    try {
      for (var i = 0; i < pageSizes.length; i++) {
        final (:width, :height) = pageSizes[i];
        if (width < 1 || height < 1) {
          throw ArgumentError('page ${i + 1} of the PDF has no size');
        }
        final asset = AssetElement(
          id: 'a00001',
          hash: hash,
          extension: 'pdf',
          kind: AssetKind.pdf,
          status: const AssetUsable(),
          x: 0,
          y: 0,
          width: width,
          height: height,
          pdfPage: i + 1,
          createdAt: created,
        );
        final paper =
            background ??
            const PageBackground(
              kind: BackgroundKind.blank,
              surfaceColor: InkColor.white,
            );
        final meta = <String, Object?>{
          'width': width,
          'height': height,
          'background': {'type': 'blank', 'color': '#FFFFFFFF'},
          'text_objects': <Object?>[],
          'assets': <Object?>[],
        };
        final content = PageContent(
          width: width,
          height: height,
          background: paper,
          layers: const [],
        );
        meta['background'] = _backgroundJson(
          EditablePage(newMeta: meta, content: content, readOnlyReason: null),
          meta,
        );
        final page = EditablePage(
          newMeta: meta,
          content: content,
          readOnlyReason: null,
          layers: [
            EditableLayer(1, [asset], const [], const []),
          ],
        );
        _applyStructure(AddPage(first + i, page));
      }
    } on Object {
      // Nothing of a half-made import stays.
      cancelGroup();
      rethrow;
    }
    endGroup();
    return first;
  }

  /// The assets of [pageIndex] that contain ([x], [y]), top-most first.
  List<AssetElement> assetsAt(int pageIndex, double x, double y) {
    final hits = <AssetElement>[];
    for (final layer in pages[pageIndex].layers.reversed) {
      for (final a in layer.assets.reversed) {
        if (a.bounds.contains(x, y)) hits.add(a);
      }
    }
    return hits;
  }

  /// The assets of [pageIndex] that a lasso around [polygon] holds: those
  /// with the center and at least three of the four corners inside.
  List<AssetElement> assetsInPolygon(
    int pageIndex,
    List<(double, double)> polygon,
  ) {
    if (polygon.length < 3) return const [];
    final hits = <AssetElement>[];
    for (final layer in pages[pageIndex].layers) {
      for (final a in layer.assets) {
        final b = a.bounds;
        final corners = [
          (b.left, b.top),
          (b.right, b.top),
          (b.right, b.bottom),
          (b.left, b.bottom),
        ].where((c) => polygonContains(polygon, c.$1, c.$2)).length;
        final center = polygonContains(
          polygon,
          (b.left + b.right) / 2,
          (b.top + b.bottom) / 2,
        );
        if (center && corners >= 3) hits.add(a);
      }
    }
    return hits;
  }

  /// Replaces assets of [pageIndex] by changed copies, one pair each (old,
  /// new), as one step. Returns the new elements in the order of [changes].
  /// Within a group, changing the same assets again merges into the change
  /// before it (a drag is one small command).
  List<AssetElement> changeAssets(
    int pageIndex,
    List<(AssetElement, AssetElement)> changes, {
    String label = 'Change image',
  }) {
    _checkEditable(pageIndex);
    final items =
        <
          ({int layer, int position, AssetElement before, AssetElement after})
        >[];
    final newOf = Map<AssetElement, AssetElement>.identity();
    for (final (old, changed) in changes) {
      newOf[old] = changed;
    }
    for (final layer in pages[pageIndex].layers) {
      for (var i = 0; i < layer.assets.length; i++) {
        final a = layer.assets[i];
        final changed = newOf[a];
        if (changed != null) {
          items.add((
            layer: layer.number,
            position: i,
            before: a,
            after: changed,
          ));
        }
      }
    }
    if (items.isEmpty) return const [];
    final result = [for (final (old, _) in changes) newOf[old]!];
    final group = _group;
    final at = group?.lastIndexWhere((c) => c is ChangeAssets) ?? -1;
    if (group != null && at >= 0) {
      final last = group[at] as ChangeAssets;
      final byAfter = {for (final m in last.items) m.after: m};
      if (last.pageIndex == pageIndex &&
          last.items.length == items.length &&
          items.every((m) => byAfter.containsKey(m.before))) {
        group[at] = ChangeAssets(pageIndex, last.label, [
          for (final m in items)
            (
              layer: m.layer,
              position: m.position,
              before: byAfter[m.before]!.before,
              after: m.after,
            ),
        ]);
        _emit(ChangeAssets(pageIndex, label, items).apply(pages));
        return result;
      }
    }
    final command = ChangeAssets(pageIndex, label, items);
    _emit(command.apply(pages));
    _record(command);
    return result;
  }

  /// Moves [targets] by ([dx], [dy]) coord units; returns the moved copies.
  List<AssetElement> moveAssets(
    int pageIndex,
    Iterable<AssetElement> targets,
    int dx,
    int dy,
  ) {
    final list = targets.toList();
    if (dx == 0 && dy == 0) return list;
    return changeAssets(pageIndex, [
      for (final a in list) (a, a.copyWith(x: a.x + dx, y: a.y + dy)),
    ], label: 'Move');
  }

  /// Removes [targets] from [pageIndex] as one step.
  int removeAssets(int pageIndex, Iterable<AssetElement> targets) {
    _checkEditable(pageIndex);
    final wanted = Set<AssetElement>.identity()..addAll(targets);
    final items = <({int layer, int position, AssetElement asset})>[];
    for (final layer in pages[pageIndex].layers) {
      for (var i = 0; i < layer.assets.length; i++) {
        if (wanted.contains(layer.assets[i])) {
          items.add((layer: layer.number, position: i, asset: layer.assets[i]));
        }
      }
    }
    if (items.isEmpty) return 0;
    final command = RemoveAssets(pageIndex, items);
    _emit(command.apply(pages));
    _record(command);
    return items.length;
  }

  /// Puts [asset] above or below the other assets of its layer. Returns false
  /// if it is not on the page or is already there.
  bool reorderAsset(
    int pageIndex,
    AssetElement asset, {
    required bool toFront,
  }) {
    _checkEditable(pageIndex);
    for (final layer in pages[pageIndex].layers) {
      final i = layer.assets.indexWhere((a) => identical(a, asset));
      if (i < 0) continue;
      final to = toFront ? layer.assets.length - 1 : 0;
      if (i == to) return false;
      final command = ReorderAsset(pageIndex, layer.number, i, to);
      _emit(command.apply(pages));
      _record(command);
      return true;
    }
    return false;
  }

  /// The `assets` array of [page]'s `meta.json`: the entries of the file are
  /// kept as they were (also keys this code does not know) and only the
  /// fields of changed assets are written.
  List<Map<String, Object?>> _assetsJson(
    EditablePage page,
    Map<String, Object?>? meta,
  ) {
    final original = <String, Map<String, Object?>>{
      for (final a in (meta?['assets'] as List<Object?>? ?? const []))
        if (a is Map && a['id'] is String)
          a['id'] as String: Map<String, Object?>.from(a),
    };
    return [
      for (final layer in page.layers)
        for (final a in layer.assets)
          {
            ...?original[a.id],
            'id': a.id,
            if (a.createdAt != null) 'created_at': a.createdAt,
            'layer': layer.number,
            'hash': a.hash,
            'extension': a.extension,
            'x': a.x,
            'y': a.y,
            'width': a.width,
            'height': a.height,
            if (a.crop case final c?)
              'crop': {
                'x': c.x,
                'y': c.y,
                'width': c.width,
                'height': c.height,
              },
            if (a.pdfPage != null) 'pdf_page': a.pdfPage,
          }..removeWhere(
            (k, v) =>
                k == 'crop' && a.crop == null ||
                k == 'pdf_page' && a.pdfPage == null,
          ),
    ];
  }

  // --- copy and paste ------------------------------------------------------

  /// What is copied of [ink], [assets] and [texts] of [pageIndex], in the
  /// drawing order of the page. Elements that are not on the page are
  /// ignored. Null if nothing is left.
  SelectionClip? copyClip(
    int pageIndex, {
    Iterable<Ink> ink = const [],
    Iterable<AssetElement> assets = const [],
    Iterable<TextElement> texts = const [],
  }) {
    final wantInk = Set<Ink>.identity()..addAll(ink);
    final wantAssets = Set<AssetElement>.identity()..addAll(assets);
    final wantTexts = Set<TextElement>.identity()..addAll(texts);
    final page = pages[pageIndex];
    final i = [
      for (final l in page.layers)
        for (final e in l.ink)
          if (wantInk.contains(e)) e,
    ];
    final a = [
      for (final l in page.layers)
        for (final e in l.assets)
          if (wantAssets.contains(e)) e,
    ];
    final t = [
      for (final l in page.layers)
        for (final e in l.texts)
          if (wantTexts.contains(e)) e,
    ];
    InkBounds? bounds = boundsOfAll(i);
    for (final e in a) {
      bounds = bounds == null ? e.bounds : bounds.union(e.bounds);
    }
    for (final e in t) {
      bounds = bounds == null ? e.bounds : bounds.union(e.bounds);
    }
    if (bounds == null) return null;
    return SelectionClip(ink: i, assets: a, texts: t, bounds: bounds);
  }

  /// Puts a copy of [clip] on the active layer of [pageIndex], moved by
  /// ([dx], [dy]) coord units, as one undo step. The copies have new ids. If
  /// the clip fits on the page, the move is shortened so that it stays on it.
  /// The pictures of the clip must belong to this note (the same file).
  Pasted pasteClip(
    int pageIndex,
    SelectionClip clip, {
    int dx = 0,
    int dy = 0,
  }) {
    _checkEditable(pageIndex);
    final page = pages[pageIndex];
    final b = clip.bounds;
    int fit(int d, double lo, double hi, int size) {
      if (hi - lo > size) return d;
      return d.clamp((-lo).ceil(), (size - hi).floor());
    }

    dx = fit(dx, b.left, b.right, page.width);
    dy = fit(dy, b.top, b.bottom, page.height);
    final ink = <Ink>[];
    final assets = <AssetElement>[];
    final texts = <TextElement>[];
    final ownGroup = _group == null;
    if (ownGroup) beginGroup('Paste');
    try {
      for (final e in clip.ink) {
        final copy = inkWithId(e.translated(dx, dy), page.nextInkId());
        addInk(pageIndex, copy);
        ink.add(copy);
      }
      for (final a in clip.assets) {
        final copy = assetCopy(a, page.nextAssetId(), a.x + dx, a.y + dy);
        _everReferenced.add(copy.assetPath);
        final command = AddAsset(pageIndex, page.activeLayerNumber, copy);
        _emit(command.apply(pages));
        _record(command);
        assets.add(copy);
      }
      for (final t in clip.texts) {
        final copy = textCopy(t, page.nextTextId(), t.x + dx, t.y + dy);
        final command = AddText(pageIndex, page.activeLayerNumber, copy);
        _emit(command.apply(pages));
        _record(command);
        texts.add(copy);
      }
    } finally {
      if (ownGroup) endGroup();
    }
    return Pasted(ink, assets, texts);
  }

  // --- texts ---------------------------------------------------------------

  /// Puts a new text object on the top layer of [pageIndex], above the texts
  /// already there. The box is [x], [y], [width], [height] in coord units.
  /// Returns the new text.
  TextElement addText(
    int pageIndex, {
    required int x,
    required int y,
    required int width,
    required int height,
    String content = '',
    FontRequest font = const FontRequest('sans-serif', GenericFamily.sansSerif),
    int fontSize = 423,
    InkColor color = InkColor.black,
    bool bold = false,
    bool italic = false,
    DateTime? now,
  }) {
    _checkEditable(pageIndex);
    if (width < 1 || height < 1 || fontSize < 1) {
      throw ArgumentError('a text box needs a size and a font size');
    }
    final page = pages[pageIndex];
    final text = TextElement(
      id: page.nextTextId(),
      x: x,
      y: y,
      width: width,
      height: height,
      content: content,
      font: font,
      fontSize: fontSize,
      color: color,
      bold: bold,
      italic: italic,
      createdAt: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
    final command = AddText(pageIndex, page.activeLayerNumber, text);
    _emit(command.apply(pages));
    _record(command);
    return text;
  }

  /// The texts of [pageIndex] whose box contains ([x], [y]), top-most first.
  List<TextElement> textsAt(int pageIndex, double x, double y) {
    final hits = <TextElement>[];
    for (final layer in pages[pageIndex].layers.reversed) {
      for (final t in layer.texts.reversed) {
        if (t.bounds.contains(x, y)) hits.add(t);
      }
    }
    return hits;
  }

  /// The texts of [pageIndex] that a lasso around [polygon] holds: those
  /// with the center and at least three of the four corners inside.
  List<TextElement> textsInPolygon(
    int pageIndex,
    List<(double, double)> polygon,
  ) {
    if (polygon.length < 3) return const [];
    final hits = <TextElement>[];
    for (final layer in pages[pageIndex].layers) {
      for (final t in layer.texts) {
        final b = t.bounds;
        final corners = [
          (b.left, b.top),
          (b.right, b.top),
          (b.right, b.bottom),
          (b.left, b.bottom),
        ].where((c) => polygonContains(polygon, c.$1, c.$2)).length;
        final center = polygonContains(
          polygon,
          (b.left + b.right) / 2,
          (b.top + b.bottom) / 2,
        );
        if (center && corners >= 3) hits.add(t);
      }
    }
    return hits;
  }

  /// Replaces texts of [pageIndex] by changed copies, one pair each (old,
  /// new), as one step; returns the new elements in the order of [changes].
  /// Within a group, changing the same texts again merges into the change
  /// before it, so typing or dragging is one step.
  List<TextElement> changeTexts(
    int pageIndex,
    List<(TextElement, TextElement)> changes, {
    String label = 'Change text',
  }) {
    _checkEditable(pageIndex);
    final items =
        <({int layer, int position, TextElement before, TextElement after})>[];
    final newOf = Map<TextElement, TextElement>.identity();
    for (final (old, changed) in changes) {
      newOf[old] = changed;
    }
    for (final layer in pages[pageIndex].layers) {
      for (var i = 0; i < layer.texts.length; i++) {
        final t = layer.texts[i];
        final changed = newOf[t];
        if (changed != null) {
          items.add((
            layer: layer.number,
            position: i,
            before: t,
            after: changed,
          ));
        }
      }
    }
    if (items.isEmpty) return const [];
    final result = [for (final (old, _) in changes) newOf[old]!];
    final group = _group;
    final at = group?.lastIndexWhere((c) => c is ChangeTexts) ?? -1;
    if (group != null && at >= 0) {
      final last = group[at] as ChangeTexts;
      final byAfter = {for (final m in last.items) m.after: m};
      if (last.pageIndex == pageIndex &&
          last.items.length == items.length &&
          items.every((m) => byAfter.containsKey(m.before))) {
        group[at] = ChangeTexts(pageIndex, last.label, [
          for (final m in items)
            (
              layer: m.layer,
              position: m.position,
              before: byAfter[m.before]!.before,
              after: m.after,
            ),
        ]);
        _emit(ChangeTexts(pageIndex, label, items).apply(pages));
        return result;
      }
    }
    final command = ChangeTexts(pageIndex, label, items);
    _emit(command.apply(pages));
    _record(command);
    return result;
  }

  /// Moves [targets] by ([dx], [dy]) coord units; returns the moved copies.
  List<TextElement> moveTexts(
    int pageIndex,
    Iterable<TextElement> targets,
    int dx,
    int dy,
  ) {
    final list = targets.toList();
    if (dx == 0 && dy == 0) return list;
    return changeTexts(pageIndex, [
      for (final t in list) (t, t.copyWith(x: t.x + dx, y: t.y + dy)),
    ], label: 'Move');
  }

  /// Gives [text] the content [content]; its spans follow. Returns the new
  /// element. Content beyond the longest a text may have (Section 8.3) is
  /// cut.
  TextElement setTextContent(int pageIndex, TextElement text, String content) {
    var c = content;
    if (c.runes.length > maxTextLength) {
      c = String.fromCharCodes(c.runes.take(maxTextLength));
    }
    return changeTexts(pageIndex, [
      (text, withContent(text, c)),
    ], label: 'Edit text').single;
  }

  /// Removes [targets] from [pageIndex] as one step.
  int removeTexts(int pageIndex, Iterable<TextElement> targets) {
    _checkEditable(pageIndex);
    final wanted = Set<TextElement>.identity()..addAll(targets);
    final items = <({int layer, int position, TextElement text})>[];
    for (final layer in pages[pageIndex].layers) {
      for (var i = 0; i < layer.texts.length; i++) {
        if (wanted.contains(layer.texts[i])) {
          items.add((layer: layer.number, position: i, text: layer.texts[i]));
        }
      }
    }
    if (items.isEmpty) return 0;
    final command = RemoveTexts(pageIndex, items);
    _emit(command.apply(pages));
    _record(command);
    return items.length;
  }

  /// Takes back everything of the open group and forgets it: nothing is put
  /// in the history. For an edit that the user abandons.
  void cancelGroup() {
    final group = _group;
    if (group == null) throw StateError('no group is open');
    _group = null;
    for (final c in group.reversed) {
      _emit(c.revert(pages));
      if (c.changesPages) _structureChanged();
    }
  }

  /// [value] as JSON text, with colour strings (`#rrggbbaa`) in capitals, so
  /// that the same colour in another notation counts as unchanged.
  static String _canonical(Object? value) => jsonEncode(
    value,
    toEncodable: (v) => v,
  ).replaceAllMapped(RegExp(r'"#[0-9a-fA-F]{8}"'), (m) => m[0]!.toUpperCase());

  /// The `text_objects` array of [page]'s `meta.json`. An entry of the file
  /// that the editor did not change is kept as it was, with all its keys;
  /// for a changed one only the fields that the spec defines are written, the
  /// other keys of the entry stay.
  List<Map<String, Object?>> _textsJson(
    EditablePage page,
    Map<String, Object?>? meta,
  ) {
    final original = <String, Map<String, Object?>>{
      for (final t in (meta?['text_objects'] as List<Object?>? ?? const []))
        if (t is Map && t['id'] is String)
          t['id'] as String: Map<String, Object?>.from(t),
    };
    const hex = _hex;
    final result = <Map<String, Object?>>[];
    for (final layer in page.layers) {
      for (final t in layer.texts) {
        final generated = <String, Object?>{
          'id': t.id,
          if (t.createdAt != null) 'created_at': t.createdAt,
          'layer': layer.number,
          'x': t.x,
          'y': t.y,
          'width': t.width,
          'height': t.height,
          'content': t.content,
          'font_family': t.font.family,
          'generic_family': t.font.generic.cssName,
          'font_size': t.fontSize,
          'color': hex(t.color),
          'bold': t.bold,
          'italic': t.italic,
          if (t.spans.isNotEmpty || t.hadSpansKey)
            'spans': [
              for (final s in t.spans)
                {
                  'start': s.start,
                  'end': s.end,
                  if (s.style.bold != null) 'bold': s.style.bold,
                  if (s.style.italic != null) 'italic': s.style.italic,
                  if (s.style.underline != null) 'underline': s.style.underline,
                  if (s.style.strikethrough != null)
                    'strikethrough': s.style.strikethrough,
                  if (s.style.color != null) 'color': hex(s.style.color!),
                  if (s.style.fontSize != null) 'font_size': s.style.fontSize,
                  if (s.style.font != null) ...{
                    'font_family': s.style.font!.family,
                    'generic_family': s.style.font!.generic.cssName,
                  },
                },
            ],
        };
        final old = original[t.id];
        if (old != null) {
          // Unchanged as far as the editor knows: keep the entry (the keys
          // the file has, also unknown ones and ones in another notation).
          final same = generated.entries.every(
            (e) => _canonical(old[e.key]) == _canonical(e.value),
          );
          if (same) {
            result.add(old);
            continue;
          }
        }
        result.add(
          {...?old, ...generated}
            ..removeWhere((k, v) => k == 'spans' && !generated.containsKey(k)),
        );
      }
    }
    return result;
  }

  /// The `meta.json` of [page] with its assets and texts as the editor has
  /// them, or null if the file's own entry is already right.
  Map<String, Object?>? _metaWithAssets(EditablePage page) {
    final meta = _metaOf(page);
    if (meta == null) return null;
    final assets = _assetsJson(page, meta);
    final texts = _textsJson(page, meta);
    final background = _backgroundJson(page, meta);
    if (jsonEncode(assets) == jsonEncode(meta['assets']) &&
        _canonical(texts) == _canonical(meta['text_objects']) &&
        identical(background, meta['background'])) {
      return null;
    }
    return {
      ...meta,
      'assets': assets,
      'text_objects': texts,
      'background': background,
    };
  }

  /// The `background` object of [page]'s `meta.json`: the one in [meta]
  /// itself if the editor did not change the background, else a new one
  /// that keeps the keys of the old one that the spec does not define.
  Object? _backgroundJson(EditablePage page, Map<String, Object?>? meta) {
    final bg = page.content?.background;
    final old = meta?['background'];
    if (bg == null) return old;
    final type = bg.kind == BackgroundKind.blank && bg.sourceType != null
        ? bg.sourceType!
        : bg.kind.name;
    final patterned = bg.kind != BackgroundKind.blank;
    final generated = <String, Object?>{
      'type': type,
      'color': _hex(bg.surfaceColor),
      if (patterned) ...{
        if (bg.patternColor != null) 'foreground_color': _hex(bg.patternColor!),
        if (bg.spacing != null) 'spacing': bg.spacing,
        if (bg.topMargin != 0 || (old is Map && old.containsKey('top_margin')))
          'top_margin': bg.topMargin,
        if (bg.lineWidth != null) 'line_width': bg.lineWidth,
      },
    };
    if (old is Map<String, Object?> &&
        generated.entries.every(
          (e) => _canonical(old[e.key]) == _canonical(e.value),
        ) &&
        (!patterned ||
            generated.containsKey('line_width') ||
            !old.containsKey('line_width'))) {
      return old;
    }
    final base = old is Map<String, Object?>
        ? Map<String, Object?>.of(old)
        : <String, Object?>{};
    if (!patterned) {
      base.removeWhere(
        (k, _) => const {
          'foreground_color',
          'spacing',
          'top_margin',
          'line_width',
        }.contains(k),
      );
    }
    return {...base, ...generated};
  }

  /// Gives the pages [pageIndexes] the background [background] as one undo
  /// step. Returns false if none of them changes.
  ///
  /// A ruled, grid or dotted background needs a pattern colour and a
  /// positive spacing (Section 6.3.1).
  bool setBackground(Iterable<int> pageIndexes, PageBackground background) {
    if (background.kind != BackgroundKind.blank &&
        (background.patternColor == null || (background.spacing ?? 0) < 1)) {
      throw ArgumentError.value(
        background,
        'background',
        'needs a pattern colour and a spacing',
      );
    }
    final changes = <int, ({PageBackground before, PageBackground after})>{};
    for (final i in pageIndexes.toSet().toList()..sort()) {
      _checkEditable(i);
      final before = pages[i].content!.background;
      if (before != background) {
        changes[i] = (before: before, after: background);
      }
    }
    if (changes.isEmpty) return false;
    final command = SetBackground(changes);
    _emit(command.apply(pages));
    _record(command);
    return true;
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

  /// The background that [addPage] gives new pages instead of the one of the
  /// model page; null: the model page's own.
  ///
  /// SPEC-AMBIGUITY: the spec has no document-level default background (see
  /// SPEC-FINDINGS F48), so this is not stored in the file; it lasts as long
  /// as the editor.
  PageBackground? newPageBackground;

  /// Adds an empty page at [at] (default: at the end) with the size of the
  /// page [like] (default: the one before it) and, unless [newPageBackground]
  /// is set, its background. Returns the index of the new page.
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
      final chosen = newPageBackground;
      content = PageContent(
        width: c.width,
        height: c.height,
        background: chosen ?? c.background,
        layers: const [],
      );
      meta = {
        'width': c.width,
        'height': c.height,
        'background': jsonDecode(jsonEncode(background)),
        'text_objects': <Object?>[],
        'assets': <Object?>[],
      };
      if (chosen != null) {
        // Same rule as for a page whose background was changed.
        meta['background'] = _backgroundJson(
          EditablePage(newMeta: meta, content: content, readOnlyReason: null),
          meta,
        );
      }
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
  SavePlan? prepareSave({DateTime? now, Uint8List? thumbnail}) {
    if (!hasUnsavedChanges) return null;
    final dropThumbnail = thumbnailStale;
    final time = (now ?? DateTime.now()).toUtc();
    final revisions = Map<EditablePage, int>.identity();
    for (final p in pages) {
      revisions[p] = p.revision;
    }
    final structural = _layoutRevision != _savedLayout;
    final ids = <String>[];
    final Uint8List bytes;
    // Asset files: new ones go in; ones that nothing uses any more go out,
    // but only if every page is known (an unreadable page may use them).
    final used = _referencedAssets();
    final canJudge = pages.every((p) => p.content != null);
    final added = <String, Uint8List>{
      for (final path in used)
        if (!_inArchive.contains(path) && assetBytes(path) != null)
          path: assetBytes(path)!,
    };
    final removed = <String>{
      if (canJudge)
        for (final path in _everReferenced)
          if (_inArchive.contains(path) && !used.contains(path)) path,
    };
    if (structural) {
      final sources = <PageSource>[];
      for (final p in pages) {
        final dirty = p.revision != p.savedRevision;
        if (p.sourceId == null) {
          sources.add(
            PageSource.created(
              meta: {
                ...p.newMeta!,
                'assets': _assetsJson(p, p.newMeta),
                'text_objects': _textsJson(p, p.newMeta),
                'background': _backgroundJson(p, p.newMeta),
              },
              strokes: encodePageStrokes(p),
            ),
          );
          ids.add(p.id);
        } else if (p.isEditable && dirty) {
          sources.add(
            PageSource.existing(
              p.sourceId!,
              strokes: encodePageStrokes(p),
              meta: _metaWithAssets(p),
            ),
          );
          ids.add(p.id);
        } else {
          sources.add(PageSource.existing(p.sourceId!));
        }
      }
      bytes = restructureOnf(
        _bytes,
        modifiedAt: time,
        pages: sources,
        newAssets: added,
        removeAssets: removed,
        thumbnail: thumbnail,
      );
    } else {
      final replacements = <String, Uint8List>{};
      for (final p in pages) {
        if (p.revision == p.savedRevision) continue;
        replacements['pages/${p.sourceId}/strokes.bin'] = encodePageStrokes(p);
        final meta = _metaWithAssets(p);
        if (meta != null) {
          replacements['pages/${p.sourceId}/meta.json'] = Uint8List.fromList(
            utf8.encode(jsonEncode(meta)),
          );
        }
        ids.add(p.id);
      }
      bytes = patchOnf(
        _bytes,
        modifiedAt: time,
        replacements: replacements,
        additions: added,
        removals: removed,
        // SPEC-AMBIGUITY: the spec does not say what a writer does with the
        // thumbnail of a page it changed (SPEC-FINDINGS F30). It is replaced
        // by [thumbnail], or removed if there is none.
        dropThumbnail: dropThumbnail,
        thumbnail: thumbnail,
      );
    }
    return SavePlan(
      bytes: bytes,
      pageRevisions: revisions,
      pages: List.of(pages),
      layoutRevision: _layoutRevision,
      structural: structural,
      thumbnail: dropThumbnail ? thumbnail : null,
      thumbnailChanged: dropThumbnail,
      pageIds: ids,
      addedAssets: added,
      removedAssets: removed,
    );
  }

  /// Records that [plan] is now in the storage. Changes made after
  /// [prepareSave] stay unsaved.
  void markSaved(SavePlan plan) {
    _bytes = plan.bytes;
    _savedLayout = plan.layoutRevision;
    if (plan.thumbnailChanged) _hasThumbnail = plan.thumbnail != null;
    _inArchive = {..._inArchive, ...plan.addedAssets.keys}
      ..removeAll(plan.removedAssets);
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
    unawaited(_layerView.close());
  }
}
