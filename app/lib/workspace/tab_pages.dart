// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import 'tab_count_button.dart';

/// Shown while a sleeping tab reads its file: a sketch of a page and the name.
class WakingPage extends StatelessWidget {
  const WakingPage({super.key, required this.name, required this.onBack});

  final String name;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return _TabPage(
      title: name,
      onBack: onBack,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              key: const Key('tab-waking'),
              width: 240,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: t.paper,
                borderRadius: BorderRadius.circular(6),
                boxShadow: [
                  BoxShadow(
                    color: t.shadow,
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final w in const [0.55, 0.9, 0.8, 0.65, 0.85])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: FractionallySizedBox(
                        widthFactor: w,
                        child: Container(
                          height: 8,
                          decoration: BoxDecoration(
                            color: t.border,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox.square(
                  dimension: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: 10),
                Text(
                  l10n.tabOpening(name),
                  style: TextStyle(color: t.muted, fontSize: 14),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The page of a tab whose file is gone.
class MissingNotePage extends StatelessWidget {
  const MissingNotePage({
    super.key,
    required this.name,
    required this.onBackToLibrary,
    required this.onClose,
  });

  final String name;
  final VoidCallback onBackToLibrary;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _Message(
      name: name,
      icon: Icons.warning_amber_rounded,
      iconColor: const Color(0xFFB7791F),
      title: l10n.tabGoneTitle,
      body: l10n.tabGoneBody(name),
      onBackToLibrary: onBackToLibrary,
      actions: [
        FilledButton(
          key: const Key('tab-gone-library'),
          onPressed: onBackToLibrary,
          child: Text(l10n.tabBackToLibrary),
        ),
        OutlinedButton(
          key: const Key('tab-gone-close'),
          onPressed: onClose,
          child: Text(l10n.tabClose),
        ),
      ],
    );
  }
}

/// The page of a tab whose file could not be read.
class UnreadableNotePage extends StatelessWidget {
  const UnreadableNotePage({
    super.key,
    required this.name,
    required this.error,
    required this.onRetry,
    required this.onBackToLibrary,
    required this.onClose,
  });

  final String name;
  final Object? error;
  final VoidCallback onRetry;
  final VoidCallback onBackToLibrary;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final detail = error == null ? '' : '$error';
    return _Message(
      name: name,
      icon: Icons.error_outline,
      iconColor: context.ink.danger,
      title: l10n.tabErrorTitle,
      body: detail.isEmpty ? name : '$name\n$detail',
      onBackToLibrary: onBackToLibrary,
      actions: [
        FilledButton(
          key: const Key('tab-error-retry'),
          onPressed: onRetry,
          child: Text(l10n.tabRetry),
        ),
        OutlinedButton(
          onPressed: onBackToLibrary,
          child: Text(l10n.tabBackToLibrary),
        ),
        OutlinedButton(onPressed: onClose, child: Text(l10n.tabClose)),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.name,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.body,
    required this.actions,
    required this.onBackToLibrary,
  });

  final String name;
  final IconData icon;
  final Color iconColor;
  final String title;
  final String body;
  final List<Widget> actions;
  final VoidCallback onBackToLibrary;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return _TabPage(
      title: name,
      onBack: onBackToLibrary,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: iconColor),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  body,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.muted, height: 1.5),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: actions,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A page of a tab that has no note to show: a bar with the back button and
/// the name, and the system back goes to the library.
class _TabPage extends StatelessWidget {
  const _TabPage({
    required this.title,
    required this.onBack,
    required this.child,
  });

  final String title;
  final VoidCallback onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: onBack),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: const [TabCountButton()],
        ),
        body: child,
      ),
    );
  }
}
