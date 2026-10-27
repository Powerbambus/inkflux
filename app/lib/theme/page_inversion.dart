// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../settings/settings_scope.dart';

/// Inverts brightness and keeps the hue: `1 - R` with the hue rotated by 180
/// degrees, so black paper becomes white and a red pen stays reddish.
///
/// This is only applied while drawing. Colors in the note are never changed.
/// Highlighter blending is done before the filter, on the light page, so it
/// looks the same as in light mode.
const pageInversionFilter = ColorFilter.matrix(<double>[
  0.574, -1.430, -0.144, 0, 255, //
  -0.426, -0.430, -0.144, 0, 255, //
  -0.426, -1.430, 0.856, 0, 255, //
  0, 0, 0, 1, 0, //
]);

/// Whether pages are shown inverted here: dark theme and the setting is on.
/// Rebuilds the caller when either changes.
bool invertPagesOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark &&
    SettingsScope.of(context).appearance.invertPagesInDarkMode;
