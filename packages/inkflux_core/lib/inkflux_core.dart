// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
/// InkFlux document model, undo/redo and mapping to the ONF format model.
library;

export 'src/document.dart';
export 'src/elements.dart';
export 'src/image_probe.dart'
    show ImageSize, ProbeFailure, ProbeResult, probeImage;
export 'src/loader.dart';
export 'src/mapping.dart' show mapDocument, maxImagePixels;
export 'src/notices.dart';
export 'src/page.dart';
