// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:file_selector/file_selector.dart' as selector;
import 'package:path_provider/path_provider.dart';

/// Where notes can be stored on this platform.
abstract class FolderService {
  /// Whether the user can pick any folder. On Android only the private
  /// directory of the app is supported for now (see docs/android-storage.md).
  bool get canChooseFolder;

  /// Whether the notes live inside the app (Android): they are removed with
  /// the app or its data, and export is the way to keep a copy.
  bool get storesInsideApp;

  /// Asks the user for a folder with the system dialog; null if cancelled.
  Future<String?> chooseFolder(String dialogTitle);

  /// The folder used when the user cannot choose one.
  Future<String> defaultFolder();
}

/// The real folder dialog and directories.
class PlatformFolderService implements FolderService {
  const PlatformFolderService();

  @override
  bool get canChooseFolder => !Platform.isAndroid && !Platform.isIOS;

  @override
  bool get storesInsideApp => Platform.isAndroid;

  @override
  Future<String?> chooseFolder(String dialogTitle) =>
      selector.getDirectoryPath(confirmButtonText: dialogTitle);

  @override
  Future<String> defaultFolder() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}InkFlux');
    await dir.create(recursive: true);
    return dir.path;
  }
}
