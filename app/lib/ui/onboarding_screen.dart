// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../settings/sync_interfaces.dart';
import '../theme/ink_tokens.dart';
import 'nextcloud_settings.dart';

/// First run: where should the notes live? "On this device" always works;
/// Nextcloud works when the app gives the screen its settings and services
/// (otherwise it is shown as coming later).
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.onContinue,
    this.storesInsideApp = false,
    this.settings,
    this.services,
    this.onContinueNextcloud,
  });

  /// "Continue" with "On this device".
  final VoidCallback onContinue;

  /// Android: say that notes live inside the app.
  final bool storesInsideApp;

  /// The Nextcloud option: the fields it edits, the services behind them, and
  /// what "Continue" does when it is chosen (switch the storage).
  final SettingsController? settings;
  final StorageServices? services;
  final Future<void> Function()? onContinueNextcloud;

  bool get nextcloudAvailable =>
      settings != null && services != null && onContinueNextcloud != null;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _fields = GlobalKey<NextcloudFieldsState>();
  bool _nextcloud = false;
  bool _busy = false;

  Future<void> _continue() async {
    if (!_nextcloud) {
      widget.onContinue();
      return;
    }
    setState(() => _busy = true);
    try {
      await _fields.currentState?.flush();
      if (!mounted) return;
      // Checks the connection, makes the first sync, opens the library.
      await runOrNotAvailable(context, widget.onContinueNextcloud!);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final available = widget.nextcloudAvailable;
    return Scaffold(
      backgroundColor: t.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: t.accent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(Icons.edit, color: t.onAccent),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l10n.onboardingTitle,
                    style: TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.6,
                      color: t.text,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    l10n.onboardingBody,
                    style: TextStyle(
                      fontSize: 15,
                      height: 22 / 15,
                      color: t.muted,
                    ),
                  ),
                  const SizedBox(height: 24),
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: available && !_busy
                        ? () => setState(() => _nextcloud = true)
                        : null,
                    child: StorageOptionCard(
                      icon: Icons.cloud_outlined,
                      title: l10n.storageNextcloud,
                      description: l10n.storageNextcloudDesc,
                      selected: available && _nextcloud,
                      enabled: available,
                      badge: available ? null : l10n.comingLater,
                      footer: available && _nextcloud
                          ? NextcloudFields(
                              key: _fields,
                              settings: widget.settings!,
                              services: widget.services!,
                              showUseButton: false,
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 14),
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _busy
                        ? null
                        : () => setState(() => _nextcloud = false),
                    child: StorageOptionCard(
                      icon: Icons.smartphone_outlined,
                      title: l10n.storageDevice,
                      description: widget.storesInsideApp
                          ? l10n.storageDeviceDescAndroid
                          : l10n.storageDeviceDesc,
                      selected: !(available && _nextcloud),
                    ),
                  ),
                  const SizedBox(height: 24),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _busy ? null : _continue,
                      child: _busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(l10n.continueLabel),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A storage choice as a radio card (first run and settings).
class StorageOptionCard extends StatelessWidget {
  const StorageOptionCard({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    this.enabled = true,
    this.badge,
    this.footer,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool selected;
  final bool enabled;
  final String? badge;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Opacity(
      opacity: enabled ? 1 : 0.6,
      child: Semantics(
        selected: selected,
        enabled: enabled,
        inMutuallyExclusiveGroup: true,
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: selected ? t.tint(0.06) : t.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected ? t.accent : t.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 22,
                    height: 22,
                    margin: const EdgeInsets.only(top: 11),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? t.accent : t.borderStrong,
                        width: 2,
                      ),
                    ),
                    child: selected
                        ? Padding(
                            padding: const EdgeInsets.all(2),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: t.accent,
                                shape: BoxShape.circle,
                              ),
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(width: 14),
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: t.tint(0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: t.accent),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (badge != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: t.surfaceAlt,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  badge!,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: t.muted,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          description,
                          style: TextStyle(
                            fontSize: 14,
                            height: 20 / 14,
                            color: t.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (footer != null) ...[const SizedBox(height: 14), footer!],
            ],
          ),
        ),
      ),
    );
  }
}
