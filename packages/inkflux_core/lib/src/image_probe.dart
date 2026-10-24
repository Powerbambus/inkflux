// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Reads image dimensions from file headers without decoding (spec Section
/// 9.2.3: the size limit is checked before decoding).
library;

import 'dart:typed_data';

/// Width and height of an image in pixels.
typedef ImageSize = ({int width, int height});

/// Why [probeImage] could not return a size.
enum ProbeFailure { wrongMagic, malformedHeader }

/// Result of [probeImage]: a size or a failure.
final class ProbeResult {
  const ProbeResult.size(ImageSize this.size) : failure = null;
  const ProbeResult.failure(ProbeFailure this.failure) : size = null;

  final ImageSize? size;
  final ProbeFailure? failure;
}

const _pngMagic = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

bool _startsWith(Uint8List b, List<int> magic) {
  if (b.length < magic.length) return false;
  for (var i = 0; i < magic.length; i++) {
    if (b[i] != magic[i]) return false;
  }
  return true;
}

/// Checks the magic number for [extension] (`png`, `jpg`, `webp`) and reads
/// the declared dimensions.
ProbeResult probeImage(String extension, Uint8List b) => switch (extension) {
  'png' => _probePng(b),
  'jpg' => _probeJpeg(b),
  'webp' => _probeWebp(b),
  _ => const ProbeResult.failure(ProbeFailure.wrongMagic),
};

ProbeResult _probePng(Uint8List b) {
  if (!_startsWith(b, _pngMagic)) {
    return const ProbeResult.failure(ProbeFailure.wrongMagic);
  }
  // Signature, then the IHDR chunk: length, "IHDR", width, height.
  if (b.length < 24 || String.fromCharCodes(b.sublist(12, 16)) != 'IHDR') {
    return const ProbeResult.failure(ProbeFailure.malformedHeader);
  }
  final d = ByteData.sublistView(b);
  return ProbeResult.size((
    width: d.getUint32(16, Endian.big),
    height: d.getUint32(20, Endian.big),
  ));
}

ProbeResult _probeJpeg(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8 || b[2] != 0xFF) {
    return const ProbeResult.failure(ProbeFailure.wrongMagic);
  }
  var i = 2;
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) {
      return const ProbeResult.failure(ProbeFailure.malformedHeader);
    }
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    // Markers without a length: TEM, RSTn, SOI, EOI.
    if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD9)) {
      i += 2;
      continue;
    }
    final length = (b[i + 2] << 8) | b[i + 3];
    final isSof =
        marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      if (i + 9 > b.length) {
        return const ProbeResult.failure(ProbeFailure.malformedHeader);
      }
      return ProbeResult.size((
        width: (b[i + 7] << 8) | b[i + 8],
        height: (b[i + 5] << 8) | b[i + 6],
      ));
    }
    if (marker == 0xDA) break; // start of scan before any frame header
    if (length < 2) {
      return const ProbeResult.failure(ProbeFailure.malformedHeader);
    }
    i += 2 + length;
  }
  return const ProbeResult.failure(ProbeFailure.malformedHeader);
}

ProbeResult _probeWebp(Uint8List b) {
  if (b.length < 12 ||
      String.fromCharCodes(b.sublist(0, 4)) != 'RIFF' ||
      String.fromCharCodes(b.sublist(8, 12)) != 'WEBP') {
    return const ProbeResult.failure(ProbeFailure.wrongMagic);
  }
  const bad = ProbeResult.failure(ProbeFailure.malformedHeader);
  if (b.length < 30) return bad;
  final kind = String.fromCharCodes(b.sublist(12, 16));
  const data = 20; // first chunk body
  switch (kind) {
    case 'VP8 ':
      if (b[data + 3] != 0x9D || b[data + 4] != 0x01 || b[data + 5] != 0x2A) {
        return bad;
      }
      return ProbeResult.size((
        width: (b[data + 6] | (b[data + 7] << 8)) & 0x3FFF,
        height: (b[data + 8] | (b[data + 9] << 8)) & 0x3FFF,
      ));
    case 'VP8L':
      if (b[data] != 0x2F) return bad;
      final bits =
          b[data + 1] |
          (b[data + 2] << 8) |
          (b[data + 3] << 16) |
          (b[data + 4] << 24);
      return ProbeResult.size((
        width: (bits & 0x3FFF) + 1,
        height: ((bits >> 14) & 0x3FFF) + 1,
      ));
    case 'VP8X':
      return ProbeResult.size((
        width: (b[data + 4] | (b[data + 5] << 8) | (b[data + 6] << 16)) + 1,
        height: (b[data + 7] | (b[data + 8] << 8) | (b[data + 9] << 16)) + 1,
      ));
  }
  return bad;
}
