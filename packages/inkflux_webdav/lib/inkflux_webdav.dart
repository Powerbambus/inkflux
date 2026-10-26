// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// WebDAV backend of the storage interface, tuned for Nextcloud. Uses
/// `dart:io`, so it is not available on the web.
library;

export 'src/connection_check.dart' show ConnectionStatus, checkNextcloud;
export 'src/webdav_storage.dart' show WebDavStorage;
