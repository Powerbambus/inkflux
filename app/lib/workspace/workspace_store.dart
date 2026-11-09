// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:inkflux_storage/local.dart';

/// One tab as it is kept between two runs: where the note is and the page
/// that was open. Nothing about tabs is ever written into a note file.
@immutable
class SavedTab {
  const SavedTab({
    required this.path,
    this.page = 1,
    this.zoom,
    this.dx,
    this.dy,
  });

  /// The storage path of the note (`Folder/Name.onf`).
  final String path;

  /// The page (1-based) that was in view.
  final int page;

  /// The zoom and the position of the pages on the screen, if the user had
  /// looked at the note.
  final double? zoom;
  final double? dx;
  final double? dy;

  Map<String, Object?> toJson() => {
    'path': path,
    'page': page,
    if (zoom != null && dx != null && dy != null) ...{
      'zoom': zoom,
      'dx': dx,
      'dy': dy,
    },
  };
}

/// The open tabs of one library.
@immutable
class SavedWorkspace {
  const SavedWorkspace({
    required this.library,
    this.tabs = const [],
    this.active,
  });

  /// Names the library the tabs belong to (storage mode and folder), so tabs
  /// of another library are never restored into this one.
  final String library;
  final List<SavedTab> tabs;

  /// Index into [tabs] of the tab that was shown; null for the library.
  final int? active;

  Map<String, Object?> toJson() => {
    'version': 1,
    'library': library,
    'tabs': [for (final t in tabs) t.toJson()],
    'active': active,
  };

  /// Reads leniently: a damaged entry is skipped, a wrong type gives null.
  static SavedWorkspace? fromJson(Object? json) {
    if (json is! Map || json['library'] is! String) return null;
    final tabs = <SavedTab>[];
    final raw = json['tabs'];
    if (raw is List) {
      for (final e in raw) {
        if (e is Map &&
            e['path'] is String &&
            (e['path'] as String).isNotEmpty) {
          final page = e['page'];
          double? number(Object? v) =>
              v is num && v.isFinite ? v.toDouble() : null;
          final zoom = number(e['zoom']);
          final dx = number(e['dx']);
          final dy = number(e['dy']);
          final complete = zoom != null && zoom > 0 && dx != null && dy != null;
          tabs.add(
            SavedTab(
              path: e['path'] as String,
              page: page is int && page >= 1 ? page : 1,
              zoom: complete ? zoom : null,
              dx: complete ? dx : null,
              dy: complete ? dy : null,
            ),
          );
        }
      }
    }
    final active = json['active'];
    return SavedWorkspace(
      library: json['library'] as String,
      tabs: tabs,
      active: active is int && active >= 0 && active < tabs.length
          ? active
          : null,
    );
  }
}

/// Where the open tabs are kept between runs. Not part of any note.
abstract class WorkspaceStore {
  /// The saved tabs, or null if there are none or they are unreadable.
  Future<SavedWorkspace?> load();

  Future<void> save(SavedWorkspace workspace);
}

/// The tabs in a JSON file, written atomically (temporary file, flush,
/// rename). A missing or damaged file gives no tabs.
class FileWorkspaceStore implements WorkspaceStore {
  FileWorkspaceStore(this.path);

  final String path;

  @override
  Future<SavedWorkspace?> load() async {
    try {
      return SavedWorkspace.fromJson(
        jsonDecode(await File(path).readAsString()),
      );
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> save(SavedWorkspace workspace) async {
    final dir = File(path).parent;
    if (!await dir.exists()) await dir.create(recursive: true);
    await writeFileAtomically(
      path,
      Uint8List.fromList(
        utf8.encode(
          const JsonEncoder.withIndent('  ').convert(workspace.toJson()),
        ),
      ),
    );
  }
}

/// The tabs in memory, for tests.
class MemoryWorkspaceStore implements WorkspaceStore {
  MemoryWorkspaceStore([this.saved]);

  SavedWorkspace? saved;
  int saves = 0;

  @override
  Future<SavedWorkspace?> load() async => saved;

  @override
  Future<void> save(SavedWorkspace workspace) async {
    saved = workspace;
    saves++;
  }
}
