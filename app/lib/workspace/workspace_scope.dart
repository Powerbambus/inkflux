// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'workspace_controller.dart';

/// Makes the [WorkspaceController] available below the workspace shell.
/// Without one (the viewer in tests, a file opened from the command line)
/// notes open as a screen of their own.
class WorkspaceScope extends InheritedNotifier<WorkspaceController> {
  const WorkspaceScope({
    super.key,
    required WorkspaceController controller,
    required super.child,
  }) : super(notifier: controller);

  /// The controller, without rebuilding when it changes.
  static WorkspaceController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<WorkspaceScope>()?.notifier;

  /// The controller, rebuilding when tabs open, close or change.
  static WorkspaceController? watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WorkspaceScope>()?.notifier;
}
