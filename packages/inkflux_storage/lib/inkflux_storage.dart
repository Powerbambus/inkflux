// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Storage interface of InkFlux: paths, entries, version tokens, the
/// [NoteStorage] interface, naming helpers and an in-memory backend. Works on
/// bytes and paths only.
library;

export 'src/entry.dart';
export 'src/exceptions.dart';
export 'src/memory_storage.dart';
export 'src/naming.dart';
export 'src/note_storage.dart';
export 'src/storage_path.dart';
