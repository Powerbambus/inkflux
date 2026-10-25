// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

/// The most pixels an embedded image may have (spec Section 9.2.3).
const maxImagePixelCount = 100000000;

/// Why a file cannot be placed as an image.
enum ImageProblem {
  /// Not an image the platform can decode.
  unsupported,

  /// More than [maxImagePixelCount] pixels.
  tooLarge,

  /// An image format, but the data is damaged.
  unreadable,
}

/// The result of [prepareImage].
sealed class ImageImport {
  const ImageImport();
}

/// An image in a format the file may embed.
final class ImageReady extends ImageImport {
  const ImageReady({
    required this.bytes,
    required this.extension,
    required this.width,
    required this.height,
  });

  /// The file as it is embedded.
  final Uint8List bytes;

  /// `png`, `jpg` or `webp`.
  final String extension;
  final int width;
  final int height;
}

final class ImageRejected extends ImageImport {
  const ImageRejected(this.problem);

  final ImageProblem problem;
}

/// The format a file's first bytes say it has: `png`, `jpg` or `webp`; null
/// for anything else.
String? sniffImageFormat(Uint8List b) {
  bool at(int i, List<int> m) {
    if (b.length < i + m.length) return false;
    for (var k = 0; k < m.length; k++) {
      if (b[i + k] != m[k]) return false;
    }
    return true;
  }

  if (at(0, const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])) {
    return 'png';
  }
  if (at(0, const [0xFF, 0xD8, 0xFF])) return 'jpg';
  if (at(0, const [0x52, 0x49, 0x46, 0x46]) &&
      at(8, const [0x57, 0x45, 0x42, 0x50])) {
    return 'webp';
  }
  return null;
}

/// The EXIF orientation (1 to 8) of a JPEG, or 1 if it has none. A reader
/// must show the pixels as stored (Section 9.2.3), so a writer has to bake
/// any other orientation into the pixels.
int jpegExifOrientation(Uint8List b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return 1;
  var i = 2;
  while (i + 4 <= b.length) {
    if (b[i] != 0xFF) return 1;
    final marker = b[i + 1];
    if (marker == 0xFF) {
      i++;
      continue;
    }
    // Start of scan or end of image: no metadata after this.
    if (marker == 0xDA || marker == 0xD9) return 1;
    final length = (b[i + 2] << 8) | b[i + 3];
    if (length < 2 || i + 2 + length > b.length) return 1;
    if (marker == 0xE1 && length >= 16) {
      final o = _exifOrientation(b, i + 4, i + 2 + length);
      if (o != null) return o;
    }
    i += 2 + length;
  }
  return 1;
}

int? _exifOrientation(Uint8List b, int start, int end) {
  const exif = [0x45, 0x78, 0x69, 0x66, 0, 0];
  for (var k = 0; k < exif.length; k++) {
    if (start + k >= end || b[start + k] != exif[k]) return null;
  }
  final tiff = start + 6;
  if (tiff + 8 > end) return null;
  final little = b[tiff] == 0x49 && b[tiff + 1] == 0x49;
  if (!little && !(b[tiff] == 0x4D && b[tiff + 1] == 0x4D)) return null;
  final d = ByteData.sublistView(b);
  final endian = little ? Endian.little : Endian.big;
  if (d.getUint16(tiff + 2, endian) != 42) return null;
  final ifd = tiff + d.getUint32(tiff + 4, endian);
  if (ifd < tiff || ifd + 2 > end) return null;
  final count = d.getUint16(ifd, endian);
  for (var n = 0; n < count; n++) {
    final entry = ifd + 2 + n * 12;
    if (entry + 12 > end) return null;
    if (d.getUint16(entry, endian) == 0x0112) {
      final v = d.getUint16(entry + 8, endian);
      return v >= 1 && v <= 8 ? v : 1;
    }
  }
  return null;
}

/// Makes a file ready to embed: PNG, JPEG and WebP go in as they are (after
/// the checks below), anything else the platform can decode is converted to
/// PNG (Section 9.2.2); a JPEG with an EXIF orientation is converted too, so
/// that the pixels are stored as they are shown (Section 9.2.3).
///
/// The size limit of Section 9.2.3 is checked on the declared size before
/// anything is decoded.
Future<ImageImport> prepareImage(Uint8List data) async {
  if (data.isEmpty) return const ImageRejected(ImageProblem.unreadable);
  final format = sniffImageFormat(data);
  if (format != null) {
    final probe = probeImage(format, data);
    final size = probe.size;
    if (size == null) return const ImageRejected(ImageProblem.unreadable);
    if (size.width < 1 ||
        size.height < 1 ||
        size.width * size.height > maxImagePixelCount) {
      return const ImageRejected(ImageProblem.tooLarge);
    }
  }
  ui.ImageDescriptor? descriptor;
  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(data);
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
    } on Exception {
      return ImageRejected(
        format == null ? ImageProblem.unsupported : ImageProblem.unreadable,
      );
    } finally {
      buffer.dispose();
    }
    final w = descriptor.width;
    final h = descriptor.height;
    if (w < 1 || h < 1 || w * h > maxImagePixelCount) {
      return const ImageRejected(ImageProblem.tooLarge);
    }
    final embedAsIs =
        format != null && (format != 'jpg' || jpegExifOrientation(data) == 1);
    final codec = await descriptor.instantiateCodec();
    final ui.Image image;
    try {
      image = (await codec.getNextFrame()).image;
    } on Exception {
      return const ImageRejected(ImageProblem.unreadable);
    } finally {
      codec.dispose();
    }
    try {
      if (embedAsIs) {
        return ImageReady(
          bytes: data,
          extension: format,
          width: image.width,
          height: image.height,
        );
      }
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) return const ImageRejected(ImageProblem.unreadable);
      return ImageReady(
        bytes: png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        extension: 'png',
        width: image.width,
        height: image.height,
      );
    } finally {
      image.dispose();
    }
  } finally {
    descriptor?.dispose();
  }
}

/// Where and how large a new image is placed on a page of [pageWidth] by
/// [pageHeight] coord units: its natural size at 96 dpi, but at most 60% of
/// the page width and 60% of its height, centered on ([centerX], [centerY])
/// and kept on the page. The aspect ratio is kept (Section 9.4.3).
({int x, int y, int width, int height}) placeImage({
  required int pixelWidth,
  required int pixelHeight,
  required int pageWidth,
  required int pageHeight,
  required double centerX,
  required double centerY,
}) {
  // 1 px at 96 dpi is 0.2646 mm, 26.46 coord units.
  const coordPerPixel = 26.4583;
  var scale = coordPerPixel;
  scale = [
    scale,
    pageWidth * 0.6 / pixelWidth,
    pageHeight * 0.6 / pixelHeight,
  ].reduce((a, b) => a < b ? a : b);
  final w = (pixelWidth * scale).round().clamp(1, pageWidth);
  final h = (pixelHeight * scale).round().clamp(1, pageHeight);
  final x = (centerX - w / 2).round().clamp(0, pageWidth - w);
  final y = (centerY - h / 2).round().clamp(0, pageHeight - h);
  return (x: x, y: y, width: w, height: h);
}
