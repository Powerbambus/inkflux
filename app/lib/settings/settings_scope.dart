// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'app_settings.dart';

/// Makes the settings available below the app. Without a scope (or before the
/// settings are loaded) the defaults apply, so widgets can be built alone in
/// tests.
class SettingsScope extends InheritedNotifier<SettingsController> {
  const SettingsScope({super.key, super.notifier, required super.child});

  /// The settings, and rebuilds the caller when they change.
  static AppSettings of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<SettingsScope>()
          ?.notifier
          ?.value ??
      const AppSettings();

  /// The settings now, without listening. For code that reads them once.
  static AppSettings read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SettingsScope>()?.notifier?.value ??
      const AppSettings();
}
