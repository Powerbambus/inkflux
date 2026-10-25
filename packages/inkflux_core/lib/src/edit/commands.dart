// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Edits as commands that can be undone and redone.
library;

import '../elements.dart';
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

/// Moves ink: puts a changed copy in place of each element, at the same
/// position in the drawing order.
final class MoveInk extends EditCommand {
  MoveInk(this.pageIndex, this.items);

  final int pageIndex;

  /// The ink before and after the move, with its layer and position.
  final List<({int layer, int position, Ink before, Ink after})> items;

  @override
  String get label => 'Move';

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
