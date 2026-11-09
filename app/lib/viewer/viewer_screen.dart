// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../l10n/app_localizations.dart';
import '../render/font_resolver.dart';
import '../render/page_render_cache.dart';
import '../render/render_strings.dart';
import '../workspace/tab_count_button.dart';
import 'document_viewport.dart';
import 'notices_screen.dart';

/// Shows the pages of a document, read-only.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.document, this.onBack});

  final Document document;

  /// Called instead of closing the screen when the user leaves it (a tab goes
  /// to the library).
  final VoidCallback? onBack;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  PageRenderCache? _cache;
  final _currentPage = ValueNotifier<int>(1);
  late final List<DocumentNotice> _notices = [...widget.document.notices];
  bool _fontNoticesAdded = false;

  void _addNotice(DocumentNotice n) {
    if (!mounted) return;
    setState(() => _notices.add(n));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_cache != null) return;
    final l10n = AppLocalizations.of(context);
    _cache = PageRenderCache(
      document: widget.document,
      strings: RenderStrings(
        missingAsset: l10n.placeholderMissingAsset,
        unsupportedAsset: l10n.placeholderUnsupportedAsset,
        corruptAsset: l10n.placeholderCorruptAsset,
        pdfNotSupported: l10n.placeholderPdfNotSupported,
      ),
      onNotice: _addNotice,
    );
    if (!_fontNoticesAdded) {
      _fontNoticesAdded = true;
      // Font substitution is a render-time event (spec Section 8.4.2).
      _notices.addAll(FontResolver().substitutionNotices(widget.document));
    }
  }

  @override
  void dispose() {
    _cache?.dispose();
    _currentPage.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final doc = widget.document;
    final onBack = widget.onBack;
    final scaffold = Scaffold(
      appBar: AppBar(
        leading: onBack == null ? null : BackButton(onPressed: onBack),
        title: Text(doc.title.isEmpty ? l10n.appName : doc.title),
        actions: [
          if (MediaQuery.sizeOf(context).width < 720) const TabCountButton(),
          IconButton(
            tooltip: l10n.noticesTooltip,
            icon: Badge(
              isLabelVisible: _notices.isNotEmpty,
              label: Text('${_notices.length}'),
              child: const Icon(Icons.info_outline),
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) =>
                    NoticesScreen(document: doc, notices: List.of(_notices)),
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: DocumentViewport(
              document: doc,
              cache: _cache!,
              unreadableTitle: l10n.unreadablePageTitle,
              unreadableDetail: l10n.unreadablePageDetail,
              onCurrentPage: (n) => _currentPage.value = n,
            ),
          ),
          Positioned(
            bottom: 16,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Material(
                  color: Theme.of(context).colorScheme.inverseSurface,
                  borderRadius: BorderRadius.circular(16),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: ValueListenableBuilder<int>(
                      valueListenable: _currentPage,
                      builder: (context, page, _) => Text(
                        l10n.pageCounter(page, doc.pageCount),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onInverseSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    if (onBack == null) return scaffold;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBack();
      },
      child: scaffold,
    );
  }
}
