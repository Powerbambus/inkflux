// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'commands.dart';

/// The undo and redo stacks.
class CommandHistory {
  CommandHistory({this.limit = 1000});

  /// Most steps kept for undo; the oldest are forgotten beyond that.
  final int limit;

  final _undo = <EditCommand>[];
  final _redo = <EditCommand>[];

  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;
  int get undoDepth => _undo.length;
  int get redoDepth => _redo.length;

  /// Records a command that has just been applied. A new edit ends the redo
  /// history.
  void record(EditCommand c) {
    _undo.add(c);
    if (_undo.length > limit) _undo.removeAt(0);
    _redo.clear();
  }

  /// The command to take back, moved to the redo stack, or null.
  EditCommand? popUndo() {
    if (_undo.isEmpty) return null;
    final c = _undo.removeLast();
    _redo.add(c);
    return c;
  }

  /// The command to do again, moved to the undo stack, or null.
  EditCommand? popRedo() {
    if (_redo.isEmpty) return null;
    final c = _redo.removeLast();
    _undo.add(c);
    return c;
  }

  void clear() {
    _undo.clear();
    _redo.clear();
  }
}
