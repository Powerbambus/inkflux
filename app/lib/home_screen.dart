// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import 'file_opening.dart';
import 'l10n/app_localizations.dart';

/// Start screen: app name and a button that opens the file dialog.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.initialFile,
    this.reader = readFileFromDisk,
    this.picker = pickFileWithDialog,
  });

  /// A file to open right after start (command-line argument).
  final String? initialFile;
  final FileReader reader;
  final FilePicker picker;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    final path = widget.initialFile;
    if (path != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openFile(context, path, reader: widget.reader);
      });
    }
  }

  Future<void> _choose() => openBytes(context, widget.picker);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appName)),
      body: Center(
        child: FilledButton(onPressed: _choose, child: Text(l10n.openFile)),
      ),
    );
  }
}
