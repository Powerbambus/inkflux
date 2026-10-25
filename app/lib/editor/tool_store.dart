// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:inkflux_storage/local.dart';

import 'tool_state.dart';

/// Where the tool settings (tool, colours, widths, finger drawing) are kept
/// between runs. Not part of any note.
abstract class ToolStore {
  /// The saved settings, or null if there are none or they are unreadable.
  Future<Object?> load();

  Future<void> save(Map<String, Object?> json);
}

/// The settings in a JSON file, written atomically (temporary file, flush,
/// rename). A missing or damaged file gives no settings.
class FileToolStore implements ToolStore {
  FileToolStore(this.path);

  final String path;

  @override
  Future<Object?> load() async {
    try {
      return jsonDecode(await File(path).readAsString());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> save(Map<String, Object?> json) async {
    final dir = File(path).parent;
    if (!await dir.exists()) await dir.create(recursive: true);
    await writeFileAtomically(
      path,
      utf8.encode(const JsonEncoder.withIndent('  ').convert(json)),
    );
  }
}

/// Settings in memory, for tests.
class MemoryToolStore implements ToolStore {
  MemoryToolStore([this.json]);

  Object? json;
  int saves = 0;

  @override
  Future<Object?> load() async => json;

  @override
  Future<void> save(Map<String, Object?> json) async {
    this.json = json;
    saves++;
  }
}

/// Makes the [ToolStore] available to the editor; without one nothing is
/// saved.
class ToolStoreScope extends InheritedWidget {
  const ToolStoreScope({super.key, required this.store, required super.child});

  final ToolStore? store;

  static ToolStore? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<ToolStoreScope>()?.store;

  @override
  bool updateShouldNotify(ToolStoreScope old) => store != old.store;
}

/// Loads [state] from [store] and saves it again shortly after each change
/// (and on [dispose]), so the last tool, colours and widths come back at the
/// next start. A failing store never disturbs the editor.
class ToolStatePersistence {
  ToolStatePersistence(
    this.state,
    this.store, {
    this.delay = const Duration(milliseconds: 500),
  }) {
    state.addListener(_onChange);
    ready = _restore();
  }

  final ToolState state;
  final ToolStore store;
  final Duration delay;
  Timer? _timer;
  bool _dirty = false;
  bool _restoring = true;

  /// Completes when the saved settings are loaded (or found unusable).
  late final Future<void> ready;

  Future<void> _restore() async {
    try {
      state.restore(await store.load());
    } on Object {
      // Unreadable settings: the defaults stay.
    }
    _restoring = false;
    _dirty = false;
  }

  void _onChange() {
    if (_restoring) return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(delay, () => unawaited(_save()));
  }

  Future<void> _save() async {
    _timer?.cancel();
    if (!_dirty) return;
    _dirty = false;
    try {
      await store.save(state.toJson());
    } on Object {
      // The settings are a convenience; the next change tries again.
    }
  }

  /// Saves pending changes and stops listening.
  Future<void> dispose() {
    state.removeListener(_onChange);
    return _save();
  }
}
