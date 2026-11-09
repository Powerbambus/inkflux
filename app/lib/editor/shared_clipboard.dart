// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:inkflux_core/inkflux_core.dart';

/// The last copy or cut, shared by all open notes.
///
/// Pictures in a clip are placements of files of the note they came from, so
/// for now a clip can be pasted only into that note ([clipFor]). Pasting
/// between notes needs the picture files to be copied as well; until then the
/// clipboard knows its owner and every other note sees no clip.
class SharedClipboard {
  SelectionClip? _clip;
  String? _owner;
  EditablePage? _source;
  final _pasteCounts = Map<EditablePage, int>.identity();

  /// The clip, if it came from the note stored at [owner] (the storage path).
  SelectionClip? clipFor(String owner) => _owner == owner ? _clip : null;

  /// The page the copy came from (null after a cut).
  EditablePage? get source => _source;

  /// How often the clip was pasted on [page] since it was copied.
  int pastesOn(EditablePage page) => _pasteCounts[page] ?? 0;

  void countPaste(EditablePage page) =>
      _pasteCounts[page] = (_pasteCounts[page] ?? 0) + 1;

  void set(SelectionClip clip, {required String owner, EditablePage? source}) {
    _clip = clip;
    _owner = owner;
    _source = source;
    _pasteCounts.clear();
  }
}
