// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../library/new_note.dart';
import '../settings/app_settings.dart';
import '../theme/ink_tokens.dart';
import 'common.dart';
import 'errors.dart';

/// Asks for a name. Returns the trimmed text, or null if cancelled or empty.
Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  required String label,
  required String confirmLabel,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (context) => _NameDialog(
    title: title,
    label: label,
    confirmLabel: confirmLabel,
    initial: initial,
  ),
);

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.confirmLabel,
    required this.initial,
  });

  final String title;
  final String label;
  final String confirmLabel;
  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void initState() {
    super.initState();
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isNotEmpty) Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return InkDialog(
      title: widget.title,
      maxWidth: 480,
      sections: [
        TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(labelText: widget.label),
          onSubmitted: (_) => _submit(),
        ),
      ],
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        ListenableBuilder(
          listenable: _controller,
          builder: (context, _) => FilledButton(
            onPressed: _controller.text.trim().isEmpty ? null : _submit,
            child: Text(widget.confirmLabel),
          ),
        ),
      ],
    );
  }
}

/// Asks before something is deleted. Nothing is deleted without this.
Future<bool> confirmDelete(
  BuildContext context, {
  required String name,
  required StorageEntry entry,
  required bool folderHasContent,
}) async {
  final l10n = AppLocalizations.of(context);
  final t = context.ink;
  final body = !entry.isFolder
      ? l10n.deleteNoteBody
      : folderHasContent
      ? l10n.deleteFolderBody
      : l10n.deleteFolderEmptyBody;
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.deleteNoteTitle(name)),
      content: Text(body),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: t.danger),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.deleteConfirm),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// What the folder picker is for.
enum PickerPurpose { move, chooseLocation }

/// Lets the user pick a folder. Returns the chosen folder or null.
Future<StoragePath?> showFolderPicker(
  BuildContext context, {
  required LibraryController library,
  required PickerPurpose purpose,
  required StoragePath start,
  StorageEntry? moving,
}) => showDialog<StoragePath>(
  context: context,
  builder: (context) => _FolderPickerDialog(
    library: library,
    purpose: purpose,
    start: start,
    moving: moving,
  ),
);

class _FolderPickerDialog extends StatefulWidget {
  const _FolderPickerDialog({
    required this.library,
    required this.purpose,
    required this.start,
    required this.moving,
  });

  final LibraryController library;
  final PickerPurpose purpose;
  final StoragePath start;
  final StorageEntry? moving;

  @override
  State<_FolderPickerDialog> createState() => _FolderPickerDialogState();
}

class _FolderPickerDialogState extends State<_FolderPickerDialog> {
  late StoragePath _at = widget.start;
  late Future<List<StorageEntry>> _folders = widget.library.subfolders(_at);

  void _go(StoragePath path) => setState(() {
    _at = path;
    _folders = widget.library.subfolders(path);
  });

  /// A folder that is being moved cannot be entered.
  bool _blocked(StoragePath path) {
    final moving = widget.moving;
    return moving != null && moving.isFolder && path.isWithin(moving.path);
  }

  Future<void> _newFolder() async {
    final l10n = AppLocalizations.of(context);
    final name = await showNameDialog(
      context,
      title: l10n.newFolderTitle,
      label: l10n.newFolderLabel,
      confirmLabel: l10n.create,
    );
    if (name == null || !mounted) return;
    final made = await runStorageOp(
      context,
      () => widget.library.createFolder(name, parentFolder: _at),
      name: name,
    );
    if (made != null && mounted) _go(made);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final moving = widget.moving;
    final isMove = widget.purpose == PickerPurpose.move;
    final title = isMove
        ? l10n.moveTitle(displayName(moving!))
        : l10n.chooseFolderDialogTitle;
    final canChoose =
        !_blocked(_at) && (!isMove || widget.library.canMove(moving!, _at));
    final crumbs = <(String, StoragePath)>[
      (l10n.storageDevice, StoragePath.root),
      for (var i = 1; i <= _at.segments.length; i++)
        (
          _at.segments[i - 1],
          StoragePath.parse(_at.segments.take(i).join('/')),
        ),
    ];
    return InkDialog(
      title: title,
      sections: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: t.background,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              for (var i = 0; i < crumbs.length; i++) ...[
                if (i > 0) Text('›', style: TextStyle(color: t.subtle)),
                InkWell(
                  onTap: () => _go(crumbs[i].$2),
                  child: Text(
                    crumbs[i].$1,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: i == crumbs.length - 1
                          ? FontWeight.w700
                          : FontWeight.w500,
                      color: i == crumbs.length - 1 ? t.text : t.muted,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        InkCard(
          padding: const EdgeInsets.all(6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280, minHeight: 60),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_at.isRoot)
                    _PickerRow(
                      icon: Icons.arrow_upward,
                      label: l10n.moveUp(
                        _at.parent!.isRoot
                            ? l10n.storageDevice
                            : _at.parent!.name,
                      ),
                      muted: true,
                      onTap: () => _go(_at.parent!),
                    ),
                  FutureBuilder<List<StorageEntry>>(
                    future: _folders,
                    builder: (context, snap) {
                      final list = snap.data ?? const [];
                      if (snap.hasData && list.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            l10n.moveNoFolders,
                            style: TextStyle(color: t.muted),
                          ),
                        );
                      }
                      return Column(
                        children: [
                          for (final f in list)
                            _PickerRow(
                              icon: Icons.folder_outlined,
                              label: f.name,
                              disabled: _blocked(f.path),
                              trailing: FutureBuilder<FolderCounts>(
                                future: widget.library.countsOf(f.path),
                                builder: (context, c) => Text(
                                  c.hasData
                                      ? l10n.notesCount(c.data!.notes)
                                      : '',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: t.muted,
                                  ),
                                ),
                              ),
                              onTap: () => _go(f.path),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _newFolder,
            icon: const Icon(Icons.add, size: 18),
            label: Text(l10n.newFolderHere),
          ),
        ),
        if (isMove) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: t.tint(0.08),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.info_outline, size: 18, color: t.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    l10n.moveInfo(
                      displayName(moving!),
                      _at.isRoot ? l10n.storageDevice : _at.value,
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      height: 19 / 13,
                      color: t.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: canChoose ? () => Navigator.of(context).pop(_at) : null,
          child: Text(isMove ? l10n.moveHere : l10n.chooseHere),
        ),
      ],
    );
  }
}

class _PickerRow extends StatelessWidget {
  const _PickerRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailing,
    this.muted = false,
    this.disabled = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool muted;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final color = disabled ? t.subtle : (muted ? t.muted : t.text);
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: disabled ? null : onTap,
      child: Container(
        height: muted ? 44 : 48,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: muted ? t.muted : t.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: muted ? 14 : 15,
                  fontWeight: muted ? FontWeight.w400 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
            ?trailing,
            if (!muted) ...[
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: 18, color: t.subtle),
            ],
          ],
        ),
      ),
    );
  }
}

/// What the user asked for in the new-note dialog.
class NewNoteRequest {
  const NewNoteRequest({
    required this.title,
    required this.paper,
    required this.size,
    required this.landscape,
    required this.paperColor,
    required this.folder,
  });

  final String title;
  final Paper paper;
  final PaperSize size;
  final bool landscape;
  final PaperColorMode paperColor;
  final StoragePath folder;
}

Future<NewNoteRequest?> showNewNoteDialog(
  BuildContext context, {
  required LibraryController library,
}) => showDialog<NewNoteRequest>(
  context: context,
  builder: (context) => _NewNoteDialog(library: library),
);

class _NewNoteDialog extends StatefulWidget {
  const _NewNoteDialog({required this.library});

  final LibraryController library;

  @override
  State<_NewNoteDialog> createState() => _NewNoteDialogState();
}

class _NewNoteDialogState extends State<_NewNoteDialog> {
  TextEditingController? _title;
  final _width = TextEditingController(text: '210');
  final _height = TextEditingController(text: '297');
  late final NewNoteChoice _start = newNoteChoiceFor(
    widget.library.settings.value.newNotes,
  );
  late Paper _paper = _start.paper;
  late PaperSize _size = _start.size;
  bool _custom = false;
  late bool _landscape = _start.landscape;
  late PaperColorMode _paperColor = _start.paperColor;
  late StoragePath _folder = widget.library.folder;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _title ??= TextEditingController(
      text: AppLocalizations.of(context).defaultNoteTitle,
    );
  }

  @override
  void dispose() {
    _title?.dispose();
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  String _sizeName(PaperSize s) {
    final l10n = AppLocalizations.of(context);
    String mm(double v) =>
        v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1);
    final label = switch (s.id) {
      'letter' => 'Letter',
      'legal' => 'Legal',
      'custom' => l10n.sizeCustom,
      final id => id.toUpperCase(),
    };
    return '$label · ${mm(s.widthMm)} × ${mm(s.heightMm)} mm';
  }

  PaperSize? get _customSize {
    final w = double.tryParse(_width.text.replaceAll(',', '.'));
    final h = double.tryParse(_height.text.replaceAll(',', '.'));
    if (w == null || h == null) return null;
    if (w < minPageMm || w > maxPageMm || h < minPageMm || h > maxPageMm) {
      return null;
    }
    return PaperSize.custom(w, h);
  }

  bool get _valid => !_custom || _customSize != null;

  Future<void> _chooseFolder() async {
    final picked = await showFolderPicker(
      context,
      library: widget.library,
      purpose: PickerPurpose.chooseLocation,
      start: _folder,
    );
    if (picked != null) setState(() => _folder = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final title = _title!;
    final papers = [
      (Paper.blank, l10n.paperBlank),
      (Paper.dots, l10n.paperDots),
      (Paper.grid, l10n.paperGrid),
      (Paper.ruled, l10n.paperRuled),
    ];
    final location = _folder.isRoot
        ? l10n.storageDevice
        : '${l10n.storageDevice} › ${_folder.segments.join(' › ')}';
    return InkDialog(
      title: l10n.newNoteTitle,
      sections: [
        TextField(
          controller: title,
          maxLength: maxTitleCharacters,
          maxLengthEnforcement:
              MaxLengthEnforcement.truncateAfterCompositionEnds,
          buildCounter: (
            _, {
            required currentLength,
            required isFocused,
            maxLength,
          }) => null,
          decoration: InputDecoration(labelText: l10n.fieldTitle),
        ),
        const SizedBox(height: 22),
        SectionLabel(l10n.paperLabel),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final (p, label) in papers) ...[
              Expanded(
                child: _PaperTile(
                  paper: p,
                  label: label,
                  selected: _paper == p,
                  onTap: () => setState(() => _paper = p),
                ),
              ),
              if (p != Paper.ruled) const SizedBox(width: 12),
            ],
          ],
        ),
        const SizedBox(height: 22),
        LayoutBuilder(
          builder: (context, constraints) {
            final stacked = constraints.maxWidth < 520;
            final size = _field(
              l10n.sizeLabel,
              _SizeMenu(
                label: _custom
                    ? _sizeName(_customSize ?? PaperSize.a4)
                    : _sizeName(_size),
                onSelected: (s) => setState(() {
                  if (s == null) {
                    _custom = true;
                  } else {
                    _custom = false;
                    _size = s;
                  }
                }),
                customLabel: l10n.sizeCustom,
                names: {for (final s in PaperSize.standard) s: _sizeName(s)},
              ),
              hint: l10n.sizeHelp,
            );
            final orientation = _field(
              l10n.orientationLabel,
              InkSegmented<bool>(
                value: _landscape,
                options: [(false, l10n.portrait), (true, l10n.landscape)],
                onChanged: (v) => setState(() => _landscape = v),
                semanticLabel: l10n.orientationLabel,
              ),
              hint: l10n.orientationFixed,
            );
            final color = _field(
              l10n.paperColorLabel,
              InkSegmented<PaperColorMode>(
                value: _paperColor,
                options: [
                  (PaperColorMode.auto, l10n.paperColorAuto),
                  (PaperColorMode.light, l10n.paperColorLight),
                  (PaperColorMode.dark, l10n.paperColorDark),
                ],
                onChanged: (v) => setState(() => _paperColor = v),
                semanticLabel: l10n.paperColorLabel,
              ),
              hint: l10n.paperColorHelp,
            );
            if (stacked) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  size,
                  const SizedBox(height: 16),
                  orientation,
                  const SizedBox(height: 16),
                  color,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: size),
                const SizedBox(width: 16),
                Expanded(child: orientation),
                const SizedBox(width: 16),
                Expanded(child: color),
              ],
            );
          },
        ),
        if (_custom) ...[
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _width,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: l10n.customWidth),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _height,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: l10n.customHeight),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          if (_customSize == null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                l10n.customRange(minPageMm.round(), maxPageMm.round()),
                style: TextStyle(fontSize: 12, color: t.danger),
              ),
            ),
        ],
        const SizedBox(height: 22),
        SectionLabel(l10n.locationLabel),
        const SizedBox(height: 8),
        Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
          decoration: BoxDecoration(
            border: Border.all(color: t.border),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(Icons.folder_outlined, color: t.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  location,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: _chooseFolder,
                icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                label: Text(l10n.change),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        ListenableBuilder(
          listenable: title,
          builder: (context, _) {
            final name = fileNameForTitle(title.text);
            final path = _folder.isRoot ? name : '${_folder.value}/$name';
            return Text(
              l10n.savedAs(path),
              style: TextStyle(fontSize: 13, color: t.muted),
            );
          },
        ),
      ],
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: !_valid
              ? null
              : () => Navigator.of(context).pop(
                  NewNoteRequest(
                    title: title.text,
                    paper: _paper,
                    size: _custom ? _customSize! : _size,
                    landscape: _landscape,
                    paperColor: _paperColor,
                    folder: _folder,
                  ),
                ),
          child: Text(l10n.create),
        ),
      ],
    );
  }

  Widget _field(String label, Widget control, {String? hint}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SectionLabel(label),
      const SizedBox(height: 8),
      control,
      if (hint != null) ...[
        const SizedBox(height: 8),
        Text(hint, style: TextStyle(fontSize: 12, color: context.ink.muted)),
      ],
    ],
  );
}

class _SizeMenu extends StatelessWidget {
  const _SizeMenu({
    required this.label,
    required this.onSelected,
    required this.customLabel,
    required this.names,
  });

  final String label;

  /// Null means "custom".
  final ValueChanged<PaperSize?> onSelected;
  final String customLabel;
  final Map<PaperSize, String> names;

  static const _customId = 'custom';

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    // A menu value of null is not reported by PopupMenuButton, so the custom
    // entry has an id of its own.
    return PopupMenuButton<String>(
      tooltip: '',
      onSelected: (id) => onSelected(
        id == _customId ? null : names.keys.firstWhere((s) => s.id == id),
      ),
      position: PopupMenuPosition.under,
      itemBuilder: (context) => [
        for (final e in names.entries)
          PopupMenuItem(value: e.key.id, child: Text(e.value)),
        PopupMenuItem(value: _customId, child: Text(customLabel)),
      ],
      child: Container(
        height: 42,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: t.surface,
          border: Border.all(color: t.border),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Icon(Icons.expand_more, size: 18, color: t.muted),
          ],
        ),
      ),
    );
  }
}

class _PaperTile extends StatelessWidget {
  const _PaperTile({
    required this.paper,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Paper paper;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            Container(
              height: 104,
              decoration: BoxDecoration(
                color: t.paper,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected ? t.accent : t.border,
                  width: selected ? 2 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CustomPaint(
                  size: Size.infinite,
                  painter: PaperPatternPainter(paper, t),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: selected ? t.accent : t.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The pattern of a paper preview (dots, grid, lines).
class PaperPatternPainter extends CustomPainter {
  const PaperPatternPainter(this.paper, this.tokens);

  final Paper paper;
  final InkTokens tokens;

  @override
  void paint(Canvas canvas, Size size) {
    switch (paper) {
      case Paper.blank:
        break;
      case Paper.dots:
        final p = Paint()..color = tokens.paperDots;
        for (var y = 6.0; y < size.height; y += 12) {
          for (var x = 6.0; x < size.width; x += 12) {
            canvas.drawRect(
              Rect.fromCenter(center: Offset(x, y), width: 1.6, height: 1.6),
              p,
            );
          }
        }
      case Paper.grid:
        final p = Paint()
          ..color = tokens.paperGrid
          ..strokeWidth = 1;
        for (var x = 0.0; x < size.width; x += 16) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
        }
        for (var y = 0.0; y < size.height; y += 16) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
      case Paper.ruled:
        final p = Paint()
          ..color = tokens.paperRuled
          ..strokeWidth = 1;
        for (var y = 19.0; y < size.height; y += 20) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
    }
  }

  @override
  bool shouldRepaint(PaperPatternPainter old) =>
      old.paper != paper || old.tokens != tokens;
}
