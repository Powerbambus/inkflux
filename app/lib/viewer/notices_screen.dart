// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../l10n/app_localizations.dart';
import 'notice_text.dart';

/// A plain list of the notices of a document.
class NoticesScreen extends StatelessWidget {
  const NoticesScreen({
    super.key,
    required this.document,
    required this.notices,
  });

  final Document document;
  final List<DocumentNotice> notices;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.noticesTitle)),
      body: notices.isEmpty
          ? Center(child: Text(l10n.noNotices))
          : ListView.separated(
              itemCount: notices.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, i) => ListTile(
                leading: const Icon(Icons.info_outline),
                title: Text(noticeText(l10n, notices[i], document)),
              ),
            ),
    );
  }
}
