// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pages, layers and the load state of a page.
library;

import 'dart:typed_data';

import 'elements.dart';

/// Background kinds (spec Section 6.3).
enum BackgroundKind { blank, ruled, grid, dotted }

/// The page surface and its pattern.
final class PageBackground {
  const PageBackground({
    required this.kind,
    required this.surfaceColor,
    this.patternColor,
    this.spacing,
    this.topMargin = 0,
    this.lineWidth,
    this.sourceType,
  });

  /// Pattern to draw. An unknown type in the file maps to [BackgroundKind.blank]
  /// (Section 6.3.3) and keeps its name in [sourceType].
  final BackgroundKind kind;
  final InkColor surfaceColor;

  /// Present for ruled, grid and dotted.
  final InkColor? patternColor;
  final int? spacing;
  final int topMargin;

  /// Line width in coord units; null means 1 physical pixel.
  final int? lineWidth;

  /// The `type` string as stored.
  final String? sourceType;

  /// A copy with the given fields replaced. [sourceType] is reset to the
  /// name of [kind] when the kind changes.
  PageBackground copyWith({
    BackgroundKind? kind,
    InkColor? surfaceColor,
    InkColor? patternColor,
    int? spacing,
  }) => PageBackground(
    kind: kind ?? this.kind,
    surfaceColor: surfaceColor ?? this.surfaceColor,
    patternColor: patternColor ?? this.patternColor,
    spacing: spacing ?? this.spacing,
    topMargin: topMargin,
    lineWidth: lineWidth,
    sourceType: kind == null || kind == this.kind ? sourceType : kind.name,
  );

  @override
  bool operator ==(Object other) =>
      other is PageBackground &&
      other.kind == kind &&
      other.surfaceColor == surfaceColor &&
      other.patternColor == patternColor &&
      other.spacing == spacing &&
      other.topMargin == topMargin &&
      other.lineWidth == lineWidth &&
      other.sourceType == sourceType;

  @override
  int get hashCode => Object.hash(
    kind,
    surfaceColor,
    patternColor,
    spacing,
    topMargin,
    lineWidth,
    sourceType,
  );
}

/// One layer of a page. Layers exist exactly when something refers to them
/// (Section 5.6). Within a layer the drawing order is fixed: assets, texts,
/// ink (Section 3.4); each list is in source order.
final class PageLayer {
  PageLayer({
    required this.number,
    List<AssetElement> assets = const [],
    List<TextElement> texts = const [],
    List<Ink> ink = const [],
  }) : assets = List.unmodifiable(assets),
       texts = List.unmodifiable(texts),
       ink = List.unmodifiable(ink);

  /// 1 to 65535; a higher number is drawn above a lower one.
  final int number;
  final List<AssetElement> assets;
  final List<TextElement> texts;
  final List<Ink> ink;
}

/// The content of a page that could be read.
final class PageContent {
  PageContent({
    required this.width,
    required this.height,
    required this.background,
    required List<PageLayer> layers,
  }) : layers = List.unmodifiable(layers);

  /// Page size in coord units (1/100 mm).
  final int width;
  final int height;
  final PageBackground background;

  /// In ascending order of [PageLayer.number].
  final List<PageLayer> layers;

  /// The same page with another background.
  PageContent withBackground(PageBackground background) => PageContent(
    width: width,
    height: height,
    background: background,
    layers: layers,
  );
}

/// Whether a page could be read (spec Section 12.3.1).
sealed class PageLoadState {
  const PageLoadState();
}

/// The page was read.
final class PageLoaded extends PageLoadState {
  const PageLoaded(this.content);

  final PageContent content;
}

/// A page-level error: only this page is affected.
final class PageUnreadable extends PageLoadState {
  const PageUnreadable({
    required this.section,
    required this.reason,
    this.rawMeta,
    this.rawStrokes,
  });

  /// Spec section of the violated rule.
  final String section;
  final String reason;

  /// The unchanged parts of the page, kept so that a later writer can put
  /// them back.
  final Uint8List? rawMeta;
  final Uint8List? rawStrokes;
}

/// A page of the document (named `NotePage` to stay clear of Flutter's `Page`).
final class NotePage {
  const NotePage({required this.id, required this.state});

  /// Identifier in the file (`p00001`).
  final String id;
  final PageLoadState state;

  /// The content, or null if the page is unreadable.
  PageContent? get content => switch (state) {
    PageLoaded(:final content) => content,
    PageUnreadable() => null,
  };

  bool get isReadable => state is PageLoaded;
}
