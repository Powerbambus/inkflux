// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

void main() {
  group('every corpus file', () {
    final files = Directory('../../testdata/onf')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.onf'))
        .toList();

    test('the corpus is not empty', () => expect(files, isNotEmpty));

    for (final f in files) {
      final name = f.uri.pathSegments.last;
      test('$name opens', () {
        final outcome = loadDocument(f.readAsBytesSync());
        if (name.contains('newer-major')) {
          expect(outcome, isA<NeedsMajorVersionConfirmation>());
        } else {
          expect(outcome, isA<LoadedDocument>());
        }
      });
    }
  });

  group('page load states', () {
    test('a page-level error affects only that page', () {
      final doc = loadCorpus('synthetic-faulty-pages.onf');
      expect(doc.pages.map((p) => p.id), [
        'p00001',
        'p00002',
        'p00003',
        'p00004',
        'p00005',
      ]);
      expect(doc.pages.map((p) => p.isReadable), [
        true,
        false,
        false,
        true,
        false,
      ]);
      expect(doc.pageCount, 5);
    });

    test('an unreadable page names the section and keeps its raw parts', () {
      final doc = loadCorpus('synthetic-faulty-pages.onf');
      final badJson = doc.pages[1].state as PageUnreadable;
      expect(badJson.section, isNotEmpty);
      expect(badJson.reason, isNotEmpty);
      expect(String.fromCharCodes(badJson.rawMeta!), startsWith('{"width"'));
      expect(badJson.rawStrokes, isNotNull);

      final badMagic = doc.pages[2].state as PageUnreadable;
      expect(badMagic.rawMeta, isNotNull);
      expect(badMagic.rawStrokes!.sublist(0, 4), [0x4F, 0x4E, 0x46, 0x58]);

      final layerZero = doc.pages[4].state as PageUnreadable;
      expect(layerZero.section, '5.6');
    });

    test('the other pages are fully mapped', () {
      final doc = loadCorpus('synthetic-faulty-pages.onf');
      for (final i in [0, 3]) {
        final c = contentOf(doc, i);
        expect(c.width, 8000);
        expect(c.layers.single.texts, hasLength(1));
      }
      expect(contentOf(doc, 0).layers.single.ink, hasLength(1));
    });

    test('a file-level error rejects the file', () {
      final garbage = Uint8List.fromList(List.filled(200, 7));
      final outcome = loadDocument(garbage);
      expect(outcome, isA<LoadFailed>());
      expect((outcome as LoadFailed).message, isNotEmpty);

      final truncated = corpusBytes('synthetic-minimal.onf');
      expect(
        loadDocument(truncated.sublist(0, truncated.length ~/ 2)),
        isA<LoadFailed>(),
      );
      expect(loadDocument(Uint8List(0)), isA<LoadFailed>());
    });
  });

  group('MAJOR version', () {
    test('a higher MAJOR version needs confirmation', () {
      final outcome = loadDocument(corpusBytes('synthetic-newer-major.onf'));
      expect(outcome, isA<NeedsMajorVersionConfirmation>());
      expect((outcome as NeedsMajorVersionConfirmation).fileVersion, '1.0.0');
    });

    test('after confirmation it opens and records the event', () {
      final outcome = loadDocument(
        corpusBytes('synthetic-newer-major.onf'),
        confirmedNewerMajor: true,
      );
      final doc = (outcome as LoadedDocument).document;
      expect(doc.formatVersion, '1.0.0');
      expect(doc.notices.whereType<MajorVersionNotice>(), hasLength(1));
      expect(doc.pages.single.isReadable, isTrue);
    });

    test('the supported version opens without a version notice', () {
      final doc = loadCorpus('synthetic-minimal.onf');
      expect(doc.notices, isEmpty);
    });
  });

  group('notices', () {
    late Document doc;
    late List<AssetElement> assets;
    setUpAll(() {
      doc = loadCorpus('synthetic-faulty-assets.onf');
      assets = contentOf(doc, 0).layers.single.assets;
    });

    AssetStatus status(int i) => assets[i].status;

    test('a usable asset has its dimensions', () {
      final s = status(0) as AssetUsable;
      expect((s.pixelWidth, s.pixelHeight), (240, 160));
    });

    test('missing, unsupported and corrupt assets', () {
      expect(status(1), isA<AssetMissing>());
      expect(status(2), isA<AssetUnsupported>());
      expect((status(3) as AssetCorrupt).reason, CorruptReason.hashMismatch);
      expect((status(4) as AssetCorrupt).reason, CorruptReason.wrongMagic);
      expect((status(5) as AssetCorrupt).reason, CorruptReason.tooLarge);
      expect(
        (status(6) as AssetCorrupt).reason,
        CorruptReason.cropOutsideImage,
      );
      expect((status(7) as AssetCorrupt).reason, CorruptReason.encryptedPdf);
    });

    test('each problem is reported once, with page and hash', () {
      expect(doc.notices.whereType<MissingAssetNotice>(), hasLength(1));
      final unsupported = doc.notices
          .whereType<UnsupportedAssetFormatNotice>()
          .single;
      expect(unsupported.extension, 'gif');
      expect(unsupported.pageId, 'p00001');
      expect(doc.notices.whereType<CorruptAssetNotice>(), hasLength(5));
      expect(
        doc.notices.whereType<MissingAssetNotice>().single.hash,
        assets[1].hash,
      );
    });

    test('a PDF the viewer cannot render is an unsupported format event', () {
      final images = loadCorpus('synthetic-images.onf');
      final pdf = contentOf(images, 1).layers.single.assets.single;
      expect(pdf.kind, AssetKind.pdf);
      expect(pdf.status, isA<AssetUnsupported>());
      expect(
        images.notices
            .whereType<UnsupportedAssetFormatNotice>()
            .single
            .extension,
        'pdf',
      );
    });

    test('a valid file has no notices', () {
      for (final n in [
        'synthetic-minimal.onf',
        'synthetic-backgrounds.onf',
        'synthetic-tools.onf',
        'synthetic-shapes.onf',
        'synthetic-text.onf',
        'synthetic-layers.onf',
        'synthetic-asset.onf',
      ]) {
        expect(loadCorpus(n).notices, isEmpty, reason: n);
      }
    });

    test('unknown values become format warnings, not errors', () {
      final d = loadCorpus('synthetic-faulty-unknown-types.onf');
      expect(d.pages.single.isReadable, isTrue);
      expect(d.notices.whereType<FormatWarningNotice>(), isNotEmpty);
    });
  });
}
