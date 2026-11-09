// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
/// InkFlux document model, undo/redo and mapping to the ONF format model.
library;

export 'src/document.dart';
export 'src/edit/clip.dart' show SelectionClip, Pasted;
export 'src/edit/command_history.dart';
export 'src/edit/commands.dart';
export 'src/edit/editable_page.dart';
export 'src/edit/ink_geometry.dart';
export 'src/edit/ink_rotate.dart';
export 'src/edit/ink_to_onf.dart' show encodePageStrokes;
export 'src/edit/note_editor.dart';
export 'src/edit/shape_edit.dart';
export 'src/edit/shape_recognizer.dart'
    show recognizeShape, shapeMinStrokeLength;
export 'src/edit/stroke_erase.dart' show eraseFromStroke;
export 'src/edit/text_editing.dart';
export 'src/elements.dart';
export 'src/image_probe.dart'
    show ImageSize, ProbeFailure, ProbeResult, probeImage;
export 'src/loader.dart';
export 'src/mapping.dart' show mapDocument, maxImagePixels;
export 'src/notices.dart';
export 'src/page.dart';
