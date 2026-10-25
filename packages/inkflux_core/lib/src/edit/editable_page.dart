// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import '../elements.dart';
import '../page.dart';

/// Why a page cannot be edited.
enum ReadOnlyReason {
  /// The page could not be read at all.
  unreadable,

  /// The page holds data that InkFlux would lose when it writes the page
  /// again (chunks or shape types it does not know, ink of the removed
  /// tool).
  keepsDataItCannotWrite,

  /// The file has a newer format version than this app writes.
  newerVersion,
}

/// One layer of an [EditablePage]: the ink, the text objects and the assets
/// can change.
final class EditableLayer {
  EditableLayer(
    this.number,
    List<AssetElement> assets,
    List<TextElement> texts,
    List<Ink> ink,
  ) : assets = List.of(assets),
      texts = List.of(texts),
      ink = List.of(ink);

  final int number;

  /// In drawing order, first to last (below the text and ink of the layer).
  /// Changed only by commands.
  final List<AssetElement> assets;

  /// In drawing order, first to last (above the assets, below the ink of the
  /// layer). Changed only by commands.
  final List<TextElement> texts;

  /// In drawing order, first to last. Changed only by commands.
  final List<Ink> ink;
}

/// A page as the editor holds it. The editor's page list can change (pages
/// are added, removed and moved), so a page is told apart by the object, not
/// by an index.
final class EditablePage {
  EditablePage({
    this.sourceId,
    this.newMeta,
    required this.content,
    required this.readOnlyReason,
    this.unreadable,
    List<EditableLayer>? layers,
  }) : layers =
           layers ??
           [
             for (final l in content?.layers ?? const <PageLayer>[])
               EditableLayer(l.number, l.assets, l.texts, l.ink),
           ];

  /// A copy of [source] with its own layers (a duplicated page); it has no
  /// place in the file yet and is written from [meta].
  EditablePage.copyOf(EditablePage source, Map<String, Object?> meta)
    : sourceId = null,
      newMeta = meta,
      content = source.content,
      readOnlyReason = null,
      unreadable = null,
      layers = [
        for (final l in source.layers)
          EditableLayer(l.number, l.assets, l.texts, l.ink),
      ];

  /// The directory of this page in the file as it is now (`p00003`), or null
  /// for a page that is not in the file yet.
  String? sourceId;

  /// For a page that is not in the file yet: the content of its
  /// `meta.json`.
  Map<String, Object?>? newMeta;

  /// The page as it was loaded: size and background (these do not change),
  /// or null for an unreadable page.
  final PageContent? content;
  final ReadOnlyReason? readOnlyReason;

  /// Why the page could not be read, for [ReadOnlyReason.unreadable].
  final PageUnreadable? unreadable;

  /// In ascending order of layer number.
  final List<EditableLayer> layers;

  /// Counts the changes to the ink; compared with [savedRevision].
  int revision = 0;
  int savedRevision = 0;

  /// A name for messages and notices: the directory in the file, or `new`.
  String get id => sourceId ?? 'new';

  bool get isEditable => readOnlyReason == null;

  int get width => content?.width ?? 0;
  int get height => content?.height ?? 0;

  // SPEC-AMBIGUITY: the spec has no active layer (SPEC-FINDINGS F31).
  /// The layer that new ink goes to: the highest one, so that it is drawn on
  /// top of everything (also above text). A page without layers gets layer 1.
  int get topLayer => layers.isEmpty ? 1 : layers.last.number;

  /// The layer [number], created (in order) if the page has no such layer.
  EditableLayer layer(int number) {
    for (final l in layers) {
      if (l.number == number) return l;
    }
    final created = EditableLayer(number, const [], const [], const []);
    layers
      ..add(created)
      ..sort((a, b) => a.number.compareTo(b.number));
    return created;
  }

  /// All ink in drawing order (layer by layer).
  Iterable<Ink> get allInk sync* {
    for (final l in layers) {
      yield* l.ink;
    }
  }

  /// An asset placement id that no asset of this page uses (Section 9.3.2).
  String nextAssetId() {
    final used = {
      for (final l in layers)
        for (final a in l.assets) a.id,
    };
    for (var n = 1; ; n++) {
      final id = 'a${n.toString().padLeft(5, '0')}';
      if (!used.contains(id)) return id;
    }
  }

  /// A text object id that no text of this page uses (Section 8.3).
  String nextTextId() {
    final used = {
      for (final l in layers)
        for (final t in l.texts) t.id,
    };
    for (var n = 1; ; n++) {
      final id = 't${n.toString().padLeft(5, '0')}';
      if (!used.contains(id)) return id;
    }
  }

  /// A stroke id that no ink of this page uses (Section 7.4.1).
  int nextInkId() {
    var max = 0;
    for (final i in allInk) {
      if (i.id > max) max = i.id;
    }
    return max + 1;
  }
}
