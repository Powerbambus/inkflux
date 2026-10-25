// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The local-folder backend. Needs `dart:io`, so it is a separate library
/// from `inkflux_storage.dart`.
library;

export 'src/local_folder_storage.dart'
    show
        LocalFolderStorage,
        LocalWriteStage,
        SimulatedCrash,
        temporaryFileSuffix,
        writeFileAtomically;
