// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';

import 'l10n/app_localizations.dart';

/// Start screen: app name and a button that will open a note file.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.appName)),
      body: Center(
        child: FilledButton(
          // Opening files arrives in a later milestone.
          onPressed: () {},
          child: Text(l10n.openFile),
        ),
      ),
    );
  }
}
