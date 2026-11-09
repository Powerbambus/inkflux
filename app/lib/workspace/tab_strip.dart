// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import '../ui/ink_icon.dart';
import 'tab_status.dart';
import 'workspace_controller.dart';

/// The strip of tabs above the page on a wide screen: the library first, then
/// the open notes. The strip scrolls sideways when the tabs do not fit and the
/// shown tab scrolls into view. Middle-click closes a tab; a right-click or a
/// long press opens its menu.
class TabStrip extends StatefulWidget {
  const TabStrip({super.key, required this.controller});

  final WorkspaceController controller;

  static const height = 44.0;
  static const libraryWidth = 128.0;
  static const minTabWidth = 140.0;
  static const maxTabWidth = 220.0;

  @override
  State<TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<TabStrip> {
  final _scroll = ScrollController();
  final _keys = <int, GlobalKey>{};
  final _libraryKey = GlobalKey();
  NoteTab? _lastActive;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _showActive() {
    final active = widget.controller.active;
    if (identical(active, _lastActive)) return;
    _lastActive = active;
    // After the build, so the tab of a note that was just opened exists.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final key = active == null ? _libraryKey : _keys[active.id];
      final context = key?.currentContext;
      if (context != null && context.mounted) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            duration: const Duration(milliseconds: 180),
            alignment: 0.5,
          ),
        );
      }
    });
  }

  Future<void> _menu(NoteTab tab, Offset at) async {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(
        at & const Size(1, 1),
        Offset.zero & overlay.size,
      ),
      items: [
        PopupMenuItem(
          value: 'close',
          child: Row(
            children: [
              Expanded(child: Text(l10n.tabClose)),
              Text('Ctrl+W', style: TextStyle(color: t.subtle, fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'others',
          enabled: widget.controller.tabs.length > 1,
          child: Text(l10n.tabCloseOthers),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(value: 'all', child: Text(l10n.tabCloseAll)),
      ],
    );
    final c = widget.controller;
    switch (choice) {
      case 'close':
        unawaited(c.close(tab));
      case 'others':
        unawaited(c.closeOthers(tab));
      case 'all':
        unawaited(c.closeAll());
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final l10n = AppLocalizations.of(context);
    final c = widget.controller;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final tabs = c.tabs;
        _keys.removeWhere((id, _) => !tabs.any((tab) => tab.id == id));
        _showActive();
        return LayoutBuilder(
          builder: (context, box) {
            const gap = 2.0;
            const pad = 8.0;
            final room =
                box.maxWidth -
                2 * pad -
                TabStrip.libraryWidth -
                gap * tabs.length;
            final width = tabs.isEmpty
                ? TabStrip.maxTabWidth
                : (room / tabs.length).clamp(
                    TabStrip.minTabWidth,
                    TabStrip.maxTabWidth,
                  );
            final needed =
                2 * pad + TabStrip.libraryWidth + tabs.length * (width + gap);
            final overflows = needed > box.maxWidth + 0.5;
            Widget list = SingleChildScrollView(
              controller: _scroll,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(pad, 6, pad, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _TabShell(
                    key: _libraryKey,
                    width: TabStrip.libraryWidth,
                    selected: c.active == null,
                    onTap: () => unawaited(c.activate(null)),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 18, color: t.muted),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _Title(
                            text: l10n.tabLibrary,
                            selected: c.active == null,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final tab in tabs) ...[
                    const SizedBox(width: gap),
                    _NoteTabItem(
                      key: _keys.putIfAbsent(tab.id, GlobalKey.new),
                      tab: tab,
                      width: width,
                      selected: identical(c.active, tab),
                      onTap: () => unawaited(c.activate(tab)),
                      onClose: () => unawaited(c.close(tab)),
                      onMenu: (at) => unawaited(_menu(tab, at)),
                    ),
                  ],
                ],
              ),
            );
            if (overflows) {
              list = ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => LinearGradient(
                  colors: const [Color(0xFF000000), Color(0x00000000)],
                  stops: [math.max(0, 1 - 64 / rect.width), 1],
                ).createShader(rect),
                child: list,
              );
            }
            return Semantics(
              container: true,
              label: l10n.openNotesTitle,
              child: Material(
                key: const Key('tab-strip'),
                color: t.backdrop,
                child: SizedBox(height: TabStrip.height, child: list),
              ),
            );
          },
        );
      },
    );
  }
}

/// The body of one tab: the shape, the colour, the tap.
class _TabShell extends StatelessWidget {
  const _TabShell({
    super.key,
    required this.width,
    required this.selected,
    required this.onTap,
    required this.child,
    this.onMenu,
    this.onMiddleClick,
  });

  final double width;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final void Function(Offset at)? onMenu;
  final VoidCallback? onMiddleClick;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Semantics(
      selected: selected,
      button: true,
      child: Listener(
        onPointerDown: (e) {
          if (e.kind == PointerDeviceKind.mouse &&
              e.buttons == kMiddleMouseButton) {
            onMiddleClick?.call();
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onSecondaryTapUp: onMenu == null
              ? null
              : (d) => onMenu!(d.globalPosition),
          onLongPressStart: onMenu == null
              ? null
              : (d) => onMenu!(d.globalPosition),
          child: Container(
            width: width,
            height: 38,
            padding: const EdgeInsets.only(left: 12, right: 8),
            decoration: BoxDecoration(
              color: selected ? t.surface : Colors.transparent,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(10),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({
    required this.text,
    required this.selected,
    this.struck = false,
  });

  final String text;
  final bool selected;
  final bool struck;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 14,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        color: struck
            ? t.subtle
            : selected
            ? t.text
            : t.textSecondary,
        decoration: struck ? TextDecoration.lineThrough : null,
      ),
    );
  }
}

class _NoteTabItem extends StatelessWidget {
  const _NoteTabItem({
    super.key,
    required this.tab,
    required this.width,
    required this.selected,
    required this.onTap,
    required this.onClose,
    required this.onMenu,
  });

  final NoteTab tab;
  final double width;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onClose;
  final void Function(Offset at) onMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return ListenableBuilder(
      listenable: tab,
      builder: (context, _) {
        final mark = markOf(tab);
        final lead = mark == TabMark.readOnly || mark == TabMark.missing;
        return _TabShell(
          width: width,
          selected: selected,
          onTap: onTap,
          onMenu: onMenu,
          onMiddleClick: onClose,
          child: Row(
            children: [
              if (lead) ...[TabMarkIcon(mark: mark), const SizedBox(width: 8)],
              Expanded(
                child: _Title(
                  text: tab.title,
                  selected: selected,
                  struck: mark == TabMark.missing,
                ),
              ),
              if (!lead && mark != TabMark.none) ...[
                const SizedBox(width: 8),
                TabMarkIcon(mark: mark),
              ],
              const SizedBox(width: 8),
              Tooltip(
                message: l10n.tabCloseTooltip,
                child: Semantics(
                  button: true,
                  label: l10n.tabClose,
                  excludeSemantics: true,
                  child: InkResponse(
                    key: const Key('tab-close'),
                    radius: 14,
                    onTap: onClose,
                    child: SizedBox.square(
                      dimension: 24,
                      child: Center(
                        child: InkIcon(
                          InkIcons.close,
                          size: 14,
                          color: selected ? t.textSecondary : t.subtle,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
