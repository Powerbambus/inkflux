// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:onf_format/onf_format.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import 'app_logo.dart';
import 'common.dart';

/// Version of the app, shown on the About screen.
const appVersion = '0.1.0';

/// Where the source code will be published. A placeholder: the repository is
/// still private.
const sourceCodeUrl = 'https://example.invalid/inkflux/source';

/// The content of the About section: version, license, source link.
class AboutContent extends StatelessWidget {
  const AboutContent({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const AppLogo(size: 64),
        const SizedBox(height: 14),
        Text(
          l10n.appName,
          style: TextStyle(
            fontSize: 28,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.56,
            color: t.text,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l10n.aboutVersion(appVersion),
          style: TextStyle(fontSize: 15, color: t.muted),
        ),
        const SizedBox(height: 2),
        Text(
          l10n.aboutOnfVersion(OnfDocument.supportedVersion),
          style: TextStyle(fontSize: 15, color: t.muted),
        ),
        const SizedBox(height: 20),
        Text(
          l10n.aboutLicense,
          style: TextStyle(
            fontSize: 15,
            height: 22 / 15,
            color: t.textSecondary,
          ),
        ),
        const SizedBox(height: 24),
        SectionLabel(l10n.aboutSource),
        const SizedBox(height: 8),
        InkCard(
          radius: 12,
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          child: Row(
            children: [
              const Expanded(
                child: SelectableText(
                  sourceCodeUrl,
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(
                    const ClipboardData(text: sourceCodeUrl),
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context)
                    ..hideCurrentSnackBar()
                    ..showSnackBar(
                      SnackBar(content: Text(l10n.aboutLinkCopied)),
                    );
                },
                icon: const Icon(Icons.copy, size: 18),
                label: Text(l10n.aboutCopyLink),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        OutlinedButton(
          onPressed: () => showLicensePage(
            context: context,
            applicationName: l10n.appName,
            applicationVersion: appVersion,
            applicationLegalese: 'AGPL-3.0-or-later',
          ),
          child: Text(l10n.aboutThirdParty),
        ),
      ],
    );
  }
}
