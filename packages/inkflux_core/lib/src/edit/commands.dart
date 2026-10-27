// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Edits as commands that can be undone and redone.
library;

import '../elements.dart';
import '../page.dart';
import 'editable_page.dart';
import 'ink_geometry.dart';

/// What an edit changed on a page: where to redraw.
final class EditChange {
  const EditChange(this.pageIndex, this.region, {this.added});

  final int pageIndex;

  /// The area that changed, in coord units.
  final InkBounds region;

  /// Set if the change only put this ink on top of the layer that is drawn
  /// last: a view that shows the page without it can draw it over what it
  /// has instead of redrawing the area.
  final Ink? added;
}

/// A change to the ink of the pages. Applying and reverting must be exact
/// inverses.
sealed class EditCommand {
  const EditCommand();

  /// A short name for the UI ("Stroke", "Erase").
  String get label;

  /// True if the command changes which pages there are or their order.
  bool get changesPages => false;

  /// Does the change to [pages] and returns what changed.
  List<EditChange> apply(List<EditablePage> pages);

  /// Takes the change back.
  List<EditChange> revert(List<EditablePage> pages);
}

/// Adds one stroke or shape on top of a layer.
final class AddInk extends EditCommand {
  const AddInk(this.pageIndex, this.layerNumber, this.ink);

  final int pageIndex;
  final int layerNumber;
  final Ink ink;

  @override
  String get label => 'Add';

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final page = pages[pageIndex];
    page.layer(layerNumber).ink.add(ink);
    // Only ink on the last layer is drawn after everything else.
    final onTop = page.layers.last.number == layerNumber;
    return [EditChange(pageIndex, ink.bounds, added: onTop ? ink : null)];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final list = pages[pageIndex].layer(layerNumber).ink;
    // The last one is the one that was added; search from the end.
    final i = list.lastIndexWhere((e) => identical(e, ink));
    if (i >= 0) list.removeAt(i);
    return [EditChange(pageIndex, ink.bounds)];
  }
}

/// Removes ink, remembering where it was so that undo puts it back at the
/// same place in the drawing order.
final class RemoveInk extends EditCommand {
  RemoveInk(this.pageIndex, this.items);

  final int pageIndex;

  /// The removed ink with its layer and the position it had.
  final List<({int layer, int position, Ink ink})> items;

  @override
  String get label => 'Erase';

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final changes = <EditChange>[];
    // From the back, so that earlier positions stay valid.
    final sorted = [...items]
      ..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? -c : b.position.compareTo(a.position);
      });
    for (final item in sorted) {
      pages[pageIndex].layer(item.layer).ink.removeAt(item.position);
      changes.add(EditChange(pageIndex, item.ink.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final changes = <EditChange>[];
    // From the front, so that every insert goes to its original position.
    final sorted = [...items]
      ..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? c : a.position.compareTo(b.position);
      });
    for (final item in sorted) {
      pages[pageIndex].layer(item.layer).ink.insert(item.position, item.ink);
      changes.add(EditChange(pageIndex, item.ink.bounds));
    }
    return changes;
  }
}

/// Replaces ink by the parts of it that remain after erasing (none: the ink
/// is deleted), at the same place in the drawing order.
final class ReplaceInk extends EditCommand {
  ReplaceInk(this.pageIndex, this.items);

  final int pageIndex;

  /// The ink before, and what replaces it, with its layer and position.
  final List<({int layer, int position, Ink before, List<Ink> after})> items;

  @override
  String get label => 'Erase';

  // Highest positions first, so that the positions of the others stay valid
  // in both directions.
  List<({int layer, int position, Ink before, List<Ink> after})> get _sorted =>
      [...items]..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? -c : b.position.compareTo(a.position);
      });

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in _sorted) {
      final list = pages[pageIndex].layer(item.layer).ink;
      list.removeAt(item.position);
      list.insertAll(item.position, item.after);
      changes.add(EditChange(pageIndex, item.before.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in _sorted) {
      final list = pages[pageIndex].layer(item.layer).ink;
      list.removeRange(item.position, item.position + item.after.length);
      list.insert(item.position, item.before);
      changes.add(EditChange(pageIndex, item.before.bounds));
    }
    return changes;
  }
}

/// Moves or reshapes ink: puts a changed copy in place of each element, at the same
/// position in the drawing order.
final class MoveInk extends EditCommand {
  MoveInk(this.pageIndex, this.items, {this.label = 'Move'});

  final int pageIndex;

  /// The ink before and after the move, with its layer and position.
  final List<({int layer, int position, Ink before, Ink after})> items;

  @override
  final String label;

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in items) {
      pages[pageIndex].layer(item.layer).ink[item.position] = item.after;
      changes
        ..add(EditChange(pageIndex, item.before.bounds))
        ..add(EditChange(pageIndex, item.after.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in items) {
      pages[pageIndex].layer(item.layer).ink[item.position] = item.before;
      changes
        ..add(EditChange(pageIndex, item.before.bounds))
        ..add(EditChange(pageIndex, item.after.bounds));
    }
    return changes;
  }
}

/// Puts an asset on a layer, by default on top of the layer's other assets.
final class AddAsset extends EditCommand {
  const AddAsset(this.pageIndex, this.layerNumber, this.asset, {this.index});

  final int pageIndex;
  final int layerNumber;
  final AssetElement asset;

  /// The position in the layer's asset order; null for the end.
  final int? index;

  @override
  String get label => 'Add image';

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final list = pages[pageIndex].layer(layerNumber).assets;
    list.insert(index ?? list.length, asset);
    return [EditChange(pageIndex, asset.bounds)];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final list = pages[pageIndex].layer(layerNumber).assets;
    list.removeWhere((a) => identical(a, asset));
    return [EditChange(pageIndex, asset.bounds)];
  }
}

/// Removes assets, remembering where they were.
final class RemoveAssets extends EditCommand {
  RemoveAssets(this.pageIndex, this.items);

  final int pageIndex;
  final List<({int layer, int position, AssetElement asset})> items;

  @override
  String get label => 'Delete image';

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final sorted = [...items]
      ..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? -c : b.position.compareTo(a.position);
      });
    final changes = <EditChange>[];
    for (final item in sorted) {
      pages[pageIndex].layer(item.layer).assets.removeAt(item.position);
      changes.add(EditChange(pageIndex, item.asset.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final sorted = [...items]
      ..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? c : a.position.compareTo(b.position);
      });
    final changes = <EditChange>[];
    for (final item in sorted) {
      pages[pageIndex]
          .layer(item.layer)
          .assets
          .insert(item.position, item.asset);
      changes.add(EditChange(pageIndex, item.asset.bounds));
    }
    return changes;
  }
}

/// Puts a changed copy (moved, resized, cropped) in place of each asset, at
/// the same position in the drawing order.
final class ChangeAssets extends EditCommand {
  ChangeAssets(this.pageIndex, this.label, this.items);

  final int pageIndex;

  @override
  final String label;
  final List<
    ({int layer, int position, AssetElement before, AssetElement after})
  >
  items;

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in items) {
      pages[pageIndex].layer(item.layer).assets[item.position] = item.after;
      changes
        ..add(EditChange(pageIndex, item.before.bounds))
        ..add(EditChange(pageIndex, item.after.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in items) {
      pages[pageIndex].layer(item.layer).assets[item.position] = item.before;
      changes
        ..add(EditChange(pageIndex, item.before.bounds))
        ..add(EditChange(pageIndex, item.after.bounds));
    }
    return changes;
  }
}

/// Moves an asset within the order of its layer.
final class ReorderAsset extends EditCommand {
  const ReorderAsset(this.pageIndex, this.layerNumber, this.from, this.to);

  final int pageIndex;
  final int layerNumber;
  final int from;
  final int to;

  @override
  String get label => 'Reorder image';

  List<EditChange> _move(List<EditablePage> pages, int a, int b) {
    final list = pages[pageIndex].layer(layerNumber).assets;
    final asset = list.removeAt(a);
    list.insert(b, asset);
    return [EditChange(pageIndex, asset.bounds)];
  }

  @override
  List<EditChange> apply(List<EditablePage> pages) => _move(pages, from, to);

  @override
  List<EditChange> revert(List<EditablePage> pages) => _move(pages, to, from);
}

/// Puts a text object on a layer, by default on top of the layer's other
/// texts.
final class AddText extends EditCommand {
  const AddText(this.pageIndex, this.layerNumber, this.text);

  final int pageIndex;
  final int layerNumber;
  final TextElement text;

  @override
  String get label => 'Add text';

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    pages[pageIndex].layer(layerNumber).texts.add(text);
    return [EditChange(pageIndex, text.bounds)];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    pages[pageIndex]
        .layer(layerNumber)
        .texts
        .removeWhere((t) => identical(t, text));
    return [EditChange(pageIndex, text.bounds)];
  }
}

/// Removes text objects, remembering where they were.
final class RemoveTexts extends EditCommand {
  RemoveTexts(this.pageIndex, this.items);

  final int pageIndex;
  final List<({int layer, int position, TextElement text})> items;

  @override
  String get label => 'Delete text';

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final sorted = [...items]
      ..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? -c : b.position.compareTo(a.position);
      });
    final changes = <EditChange>[];
    for (final item in sorted) {
      pages[pageIndex].layer(item.layer).texts.removeAt(item.position);
      changes.add(EditChange(pageIndex, item.text.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final sorted = [...items]
      ..sort((a, b) {
        final c = a.layer.compareTo(b.layer);
        return c != 0 ? c : a.position.compareTo(b.position);
      });
    final changes = <EditChange>[];
    for (final item in sorted) {
      pages[pageIndex].layer(item.layer).texts.insert(item.position, item.text);
      changes.add(EditChange(pageIndex, item.text.bounds));
    }
    return changes;
  }
}

/// Puts a changed copy (moved, resized, other content or style) in place of
/// each text object, at the same position in the drawing order.
final class ChangeTexts extends EditCommand {
  ChangeTexts(this.pageIndex, this.label, this.items);

  final int pageIndex;

  @override
  final String label;
  final List<({int layer, int position, TextElement before, TextElement after})>
  items;

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in items) {
      pages[pageIndex].layer(item.layer).texts[item.position] = item.after;
      changes
        ..add(EditChange(pageIndex, item.before.bounds))
        ..add(EditChange(pageIndex, item.after.bounds));
    }
    return changes;
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    final changes = <EditChange>[];
    for (final item in items) {
      pages[pageIndex].layer(item.layer).texts[item.position] = item.before;
      changes
        ..add(EditChange(pageIndex, item.before.bounds))
        ..add(EditChange(pageIndex, item.after.bounds));
    }
    return changes;
  }
}

/// Several commands that count as one step of the history.
final class CompositeCommand extends EditCommand {
  const CompositeCommand(this.label, this.commands);

  @override
  final String label;
  final List<EditCommand> commands;

  @override
  bool get changesPages => commands.any((c) => c.changesPages);

  @override
  List<EditChange> apply(List<EditablePage> pages) => [
    for (final c in commands) ...c.apply(pages),
  ];

  @override
  List<EditChange> revert(List<EditablePage> pages) => [
    for (final c in commands.reversed) ...c.revert(pages),
  ];
}

/// Puts a page at [index].
final class AddPage extends EditCommand {
  const AddPage(this.index, this.page);

  final int index;
  final EditablePage page;

  @override
  String get label => 'Add page';

  @override
  bool get changesPages => true;

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    pages.insert(index, page);
    return const [];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    pages.removeAt(index);
    return const [];
  }
}

/// Removes pages, remembering their places.
final class RemovePages extends EditCommand {
  const RemovePages(this.items);

  /// The pages with the index each had before the removal, ascending.
  final List<({int index, EditablePage page})> items;

  @override
  String get label => 'Delete pages';

  @override
  bool get changesPages => true;

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    for (final item in items.reversed) {
      pages.removeAt(item.index);
    }
    return const [];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    for (final item in items) {
      pages.insert(item.index, item.page);
    }
    return const [];
  }
}

/// Moves the page at [from] so that it ends up at [to].
final class MovePage extends EditCommand {
  const MovePage(this.from, this.to);

  final int from;
  final int to;

  @override
  String get label => 'Move page';

  @override
  bool get changesPages => true;

  static void _move(List<EditablePage> pages, int from, int to) {
    pages.insert(to, pages.removeAt(from));
  }

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    _move(pages, from, to);
    return const [];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    _move(pages, to, from);
    return const [];
  }
}

/// Gives layers other numbers: moving a layer up or down, or making room
/// between two layers. Only the numbers change; each layer keeps its content.
final class RenumberLayers extends EditCommand {
  const RenumberLayers(this.pageIndex, this.changes);

  final int pageIndex;

  /// The layers that change, as old number to new number. The new numbers
  /// are those of the layers that do not change plus these; none is used
  /// twice.
  final Map<int, int> changes;

  @override
  String get label => 'Layers';

  static const _everything = InkBounds(-1e9, -1e9, 1e9, 1e9);

  void _set(EditablePage page, Map<int, int> map) {
    for (final l in page.layers) {
      final to = map[l.number];
      if (to != null) l.number = to;
    }
    final active = page.activeLayer;
    if (active != null && map.containsKey(active)) {
      page.activeLayer = map[active];
    }
    page.layers.sort((a, b) => a.number.compareTo(b.number));
  }

  @override
  List<EditChange> apply(List<EditablePage> pages) {
    _set(pages[pageIndex], changes);
    return [EditChange(pageIndex, _everything)];
  }

  @override
  List<EditChange> revert(List<EditablePage> pages) {
    _set(pages[pageIndex], {for (final e in changes.entries) e.value: e.key});
    return [EditChange(pageIndex, _everything)];
  }
}

/// Gives pages another background (kind, colours, spacing). One step for all
/// the pages it names.
final class SetBackground extends EditCommand {
  const SetBackground(this.changes);

  /// The pages by index, with the background before and after.
  final Map<int, ({PageBackground before, PageBackground after})> changes;

  @override
  String get label => 'Background';

  static const _everything = InkBounds(-1e9, -1e9, 1e9, 1e9);

  List<EditChange> _set(
    List<EditablePage> pages,
    PageBackground Function(({PageBackground before, PageBackground after}) c)
    pick,
  ) {
    final result = <EditChange>[];
    for (final e in changes.entries) {
      final page = pages[e.key];
      page.content = page.content!.withBackground(pick(e.value));
      result.add(EditChange(e.key, _everything));
    }
    return result;
  }

  @override
  List<EditChange> apply(List<EditablePage> pages) =>
      _set(pages, (c) => c.after);

  @override
  List<EditChange> revert(List<EditablePage> pages) =>
      _set(pages, (c) => c.before);
}
