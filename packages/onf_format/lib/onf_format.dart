// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Reader and writer for the Open Note Format (ONF) 0.5.0.
library;

export 'src/container.dart' show OnfLimits;
export 'src/issues.dart'
    show OnfFormatException, OnfIssue, OnfScope, OnfSeverity;
export 'src/model.dart';
export 'src/reader.dart'
    show
        OnfPageSlot,
        OnfReadOptions,
        OnfReadResult,
        OnfSummary,
        OnfVersionMismatch,
        readOnf,
        readOnfSummary;
export 'src/sha256.dart' show sha256Hex;
export 'src/strokes_codec.dart' show decodeStrokes, encodeStrokes;
export 'src/varint.dart';
export 'src/restructure.dart' show PageSource, readPageMeta, restructureOnf;
export 'src/writer.dart' show patchOnf, validateDocument, writeOnf;
