// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Binary codec for `strokes.bin` (spec Section 7).
library;

import 'dart:typed_data';

import 'issues.dart';
import 'model.dart';
import 'varint.dart';

const _magic = [0x4F, 0x4E, 0x46, 0x53];
const _binaryVersion = 2;

const _chunkStroke = 0x0001;
const _chunkEnd = 0x0002;
const _chunkShape = 0x0003;

const _flagHasTilt = 1 << 0;
const _flagHasAzimuth = 1 << 1;
const _flagNoPressure = 1 << 2;
const _flagNoTimestamp = 1 << 3;
const _flagHasCreatedAt = 1 << 4;
const _flagNoTaperStart = 1 << 5;
const _flagNoTaperEnd = 1 << 6;

const _i32Min = -2147483648;
const _i32Max = 2147483647;

/// Called for recoverable conditions during decoding.
typedef WarningSink = void Function(String section, String message);

/// Decodes a complete `strokes.bin`.
///
/// Throws [PageFormatException] for every condition that Section 7 marks as
/// malformed or as an unreadable version.
List<OnfInk> decodeStrokes(Uint8List data, {WarningSink? warn}) {
  if (data.length < 8) {
    throw PageFormatException('7.2', 'strokes.bin is shorter than its header');
  }
  for (var i = 0; i < 4; i++) {
    if (data[i] != _magic[i]) {
      throw PageFormatException('7.2', 'incorrect magic bytes');
    }
  }
  final bd = ByteData.sublistView(data);
  final version = bd.getUint16(4, Endian.little);
  if (version == 0) {
    throw PageFormatException('7.2', 'binary version 0 is malformed');
  }
  if (version != _binaryVersion) {
    throw PageFormatException(
      '7.2',
      'version mismatch: file has binary version $version, '
          'reader implements $_binaryVersion',
    );
  }
  if (data[6] != 0 || data[7] != 0) {
    warn?.call('7.2', 'non-zero reserved header bytes ignored');
  }

  final ink = <OnfInk>[];
  final seenIds = <int>{};
  var pos = 8;
  while (pos < data.length) {
    final remaining = data.length - pos;
    if (remaining < 6) {
      throw PageFormatException(
        '7.3.2',
        '$remaining trailing bytes cannot hold a chunk header',
      );
    }
    final type = bd.getUint16(pos, Endian.little);
    final length = bd.getUint32(pos + 2, Endian.little);
    if (length > remaining - 6) {
      throw PageFormatException(
        '7.3.2',
        'chunk_length $length exceeds the remaining ${remaining - 6} bytes',
      );
    }
    final bodyStart = pos + 6;
    final bodyEnd = bodyStart + length;
    pos = bodyEnd;
    switch (type) {
      case _chunkEnd:
        return ink;
      case _chunkStroke:
        final s = _decodeStroke(data, bodyStart, bodyEnd, seenIds, warn);
        if (s != null) ink.add(s);
      case _chunkShape:
        final s = _decodeShape(data, bodyStart, bodyEnd, seenIds, warn);
        if (s != null) ink.add(s);
      default:
        warn?.call('10.5.2', 'unknown chunk type $type skipped');
    }
  }
  return ink;
}

OnfInk? _decodeStroke(
  Uint8List data,
  int start,
  int end,
  Set<int> seenIds,
  WarningSink? warn,
) {
  final bd = ByteData.sublistView(data, start, end);
  if (bd.lengthInBytes < 20) {
    throw PageFormatException('7.3.2', 'STROKE body shorter than its header');
  }
  final strokeId = bd.getUint32(0, Endian.little);
  final color = OnfColor.fromBytes(
    bd.getUint8(4),
    bd.getUint8(5),
    bd.getUint8(6),
    bd.getUint8(7),
  );
  final toolType = bd.getUint16(8, Endian.little);
  final baseWidth = bd.getUint16(10, Endian.little);
  final flags = bd.getUint16(12, Endian.little);
  final layer = bd.getUint16(14, Endian.little);
  final sampleCount = bd.getUint32(16, Endian.little);
  var off = 20;
  int? createdAt;
  if (flags & _flagHasCreatedAt != 0) {
    if (bd.lengthInBytes < 28) {
      throw PageFormatException('7.3.2', 'STROKE body shorter than its header');
    }
    // SPEC-AMBIGUITY: Section 5.5 allows 2^64-1 in binary data but 2^53-1
    // in JSON; Dart ints are signed 64 bit, so values from 2^63 read negative.
    createdAt = bd.getUint64(20, Endian.little);
    off = 28;
  }
  if (sampleCount == 0) {
    throw PageFormatException('7.3.2', 'sample_count is 0');
  }
  if (baseWidth == 0) {
    throw PageFormatException('7.3.2', 'base_width is 0');
  }
  if (layer == 0) {
    throw PageFormatException('5.6', 'layer is 0');
  }
  if (!seenIds.add(strokeId)) {
    throw PageFormatException('7.3.2', 'duplicate stroke_id $strokeId');
  }

  final hasTilt = flags & _flagHasTilt != 0;
  final hasAzimuth = flags & _flagHasAzimuth != 0;
  final noTimestamp = flags & _flagNoTimestamp != 0;
  final noPressure = flags & _flagNoPressure != 0;

  final minSampleBytes = noTimestamp ? 3 : 4;
  if (sampleCount > (bd.lengthInBytes - off) ~/ minSampleBytes) {
    throw PageFormatException(
      '7.3.2',
      'sample_count $sampleCount needs more bytes than the chunk contains',
    );
  }

  final samples = <OnfSample>[];
  var x = 0, y = 0, p = 0, t = 0, tx = 0, ty = 0, az = 0;
  var pos = start + off;
  try {
    int zig() {
      final r = decodeVarint(data, pos, end: end);
      pos = r.next;
      return zigzagDecode(r.value);
    }

    for (var i = 0; i < sampleCount; i++) {
      x += zig();
      y += zig();
      p += zig();
      if (!noTimestamp) {
        final r = decodeVarint(data, pos, max: varintMaxTimestamp, end: end);
        pos = r.next;
        t += r.value;
      }
      if (hasTilt) {
        tx += zig();
        ty += zig();
      }
      if (hasAzimuth) az += zig();
      _checkRange('x', x, _i32Min, _i32Max);
      _checkRange('y', y, _i32Min, _i32Max);
      _checkRange('pressure', p, 0, 255);
      if (!noTimestamp) _checkRange('timestamp', t, 0, varintMaxTimestamp);
      if (hasTilt) {
        _checkRange('tilt_x', tx, -90, 90);
        _checkRange('tilt_y', ty, -90, 90);
      }
      if (hasAzimuth) _checkRange('azimuth', az, 0, 35999);
      if (noPressure && p != 255) {
        // SPEC-AMBIGUITY: Section 7.5.4 requires 255 but gives no reader rule.
        warn?.call('7.5.4', 'NO_PRESSURE stroke has pressure $p, not 255');
      }
      samples.add(
        OnfSample(
          x: x,
          y: y,
          pressure: p,
          timestamp: noTimestamp ? null : t,
          tiltX: hasTilt ? tx : null,
          tiltY: hasTilt ? ty : null,
          azimuth: hasAzimuth ? az : null,
        ),
      );
    }
  } on VarintException catch (e) {
    throw PageFormatException('2.3.2', e.message);
  }

  if (toolType == OnfTool.removed) {
    warn?.call('7.4.2', 'stroke $strokeId with tool type 4 skipped');
    return null;
  }
  if (toolType > OnfTool.highlighter) {
    warn?.call('7.4.2', 'unknown tool type $toolType, using ballpoint pen');
  }
  return OnfStroke(
    strokeId: strokeId,
    color: color,
    toolType: toolType,
    baseWidth: baseWidth,
    layer: layer,
    createdAt: createdAt,
    samples: samples,
    hasTilt: hasTilt,
    hasAzimuth: hasAzimuth,
    noPressure: noPressure,
    noTimestamp: noTimestamp,
    noTaperStart: flags & _flagNoTaperStart != 0,
    noTaperEnd: flags & _flagNoTaperEnd != 0,
  );
}

void _checkRange(String field, int value, int min, int max) {
  if (value < min || value > max) {
    throw PageFormatException(
      '7.5.2',
      'accumulated $field $value is outside $min to $max',
    );
  }
}

OnfInk? _decodeShape(
  Uint8List data,
  int start,
  int end,
  Set<int> seenIds,
  WarningSink? warn,
) {
  final bd = ByteData.sublistView(data, start, end);
  if (bd.lengthInBytes < 16) {
    throw PageFormatException('7.3.2', 'SHAPE body shorter than its header');
  }
  final strokeId = bd.getUint32(0, Endian.little);
  final color = OnfColor.fromBytes(
    bd.getUint8(4),
    bd.getUint8(5),
    bd.getUint8(6),
    bd.getUint8(7),
  );
  final toolType = bd.getUint16(8, Endian.little);
  final baseWidth = bd.getUint16(10, Endian.little);
  final flags = bd.getUint16(12, Endian.little);
  final layer = bd.getUint16(14, Endian.little);
  var off = 16;
  int? createdAt;
  if (flags & _flagHasCreatedAt != 0) {
    if (bd.lengthInBytes < 24 + 2) {
      throw PageFormatException('7.3.2', 'SHAPE body shorter than its header');
    }
    createdAt = bd.getUint64(16, Endian.little);
    off = 24;
  }
  if (bd.lengthInBytes < off + 2) {
    throw PageFormatException('7.3.2', 'SHAPE body shorter than its header');
  }
  if (baseWidth == 0) {
    throw PageFormatException('7.3.2', 'base_width is 0');
  }
  if (layer == 0) {
    throw PageFormatException('5.6', 'layer is 0');
  }
  if (!seenIds.add(strokeId)) {
    throw PageFormatException('7.3.2', 'duplicate stroke_id $strokeId');
  }
  final shapeType = bd.getUint16(off, Endian.little);
  off += 2;
  final paramSize = switch (shapeType) {
    1 || 2 => 18,
    3 => 16,
    4 => 24,
    _ => -1,
  };
  if (paramSize < 0) {
    warn?.call('7.9.3', 'unknown shape type $shapeType skipped');
    return null;
  }
  if (bd.lengthInBytes - off < paramSize) {
    throw PageFormatException(
      '7.3.2',
      'SHAPE body shorter than the parameters of shape type $shapeType',
    );
  }
  int i32(int o) => bd.getInt32(off + o, Endian.little);
  int rotation() {
    final r = bd.getUint16(off + 16, Endian.little);
    if (r >= 36000) {
      throw PageFormatException('7.9.6', 'rotation $r is not below 36000');
    }
    return r;
  }

  final OnfShapeGeometry geometry;
  switch (shapeType) {
    case 1:
      final rx = i32(8), ry = i32(12);
      if (rx <= 0 || ry <= 0) {
        throw PageFormatException('7.9.4', 'ellipse semi-axes must be > 0');
      }
      geometry = OnfEllipse(
        cx: i32(0),
        cy: i32(4),
        rx: rx,
        ry: ry,
        rotation: rotation(),
      );
    case 2:
      final w = i32(8), h = i32(12);
      if (w <= 0 || h <= 0) {
        throw PageFormatException('7.9.4', 'rectangle extents must be > 0');
      }
      geometry = OnfRectangle(
        cx: i32(0),
        cy: i32(4),
        width: w,
        height: h,
        rotation: rotation(),
      );
    case 3:
      geometry = OnfLine(x1: i32(0), y1: i32(4), x2: i32(8), y2: i32(12));
    default:
      geometry = OnfTriangle(
        x1: i32(0),
        y1: i32(4),
        x2: i32(8),
        y2: i32(12),
        x3: i32(16),
        y3: i32(20),
      );
  }
  if (toolType == OnfTool.removed) {
    warn?.call('7.4.2', 'shape $strokeId with tool type 4 skipped');
    return null;
  }
  if (toolType > OnfTool.highlighter) {
    warn?.call('7.4.2', 'unknown tool type $toolType, using ballpoint pen');
  }
  return OnfShape(
    strokeId: strokeId,
    color: color,
    toolType: toolType,
    baseWidth: baseWidth,
    layer: layer,
    createdAt: createdAt,
    geometry: geometry,
  );
}

/// Encodes ink as a complete `strokes.bin`, ending with an `END` chunk.
///
/// The ink must already be valid (see `validateDocument`).
Uint8List encodeStrokes(List<OnfInk> ink) {
  final out = BytesBuilder(copy: false);
  out.add([..._magic, _binaryVersion, 0, 0, 0]);
  for (final item in ink) {
    switch (item) {
      case OnfStroke():
        _writeChunk(out, _chunkStroke, _encodeStroke(item));
      case OnfShape():
        _writeChunk(out, _chunkShape, _encodeShape(item));
    }
  }
  _writeChunk(out, _chunkEnd, Uint8List(0));
  return out.takeBytes();
}

void _writeChunk(BytesBuilder out, int type, Uint8List body) {
  final head = ByteData(6)
    ..setUint16(0, type, Endian.little)
    ..setUint32(2, body.length, Endian.little);
  out
    ..add(head.buffer.asUint8List())
    ..add(body);
}

void _putColor(ByteData bd, int off, OnfColor c) {
  bd
    ..setUint8(off, c.red)
    ..setUint8(off + 1, c.green)
    ..setUint8(off + 2, c.blue)
    ..setUint8(off + 3, c.alpha);
}

Uint8List _encodeStroke(OnfStroke s) {
  var flags = 0;
  if (s.hasTilt) flags |= _flagHasTilt;
  if (s.hasAzimuth) flags |= _flagHasAzimuth;
  if (s.noPressure) flags |= _flagNoPressure;
  if (s.noTimestamp) flags |= _flagNoTimestamp;
  if (s.createdAt != null) flags |= _flagHasCreatedAt;
  if (s.noTaperStart) flags |= _flagNoTaperStart;
  if (s.noTaperEnd) flags |= _flagNoTaperEnd;

  final head = ByteData(s.createdAt != null ? 28 : 20)
    ..setUint32(0, s.strokeId, Endian.little)
    ..setUint16(8, s.toolType, Endian.little)
    ..setUint16(10, s.baseWidth, Endian.little)
    ..setUint16(12, flags, Endian.little)
    ..setUint16(14, s.layer, Endian.little)
    ..setUint32(16, s.samples.length, Endian.little);
  _putColor(head, 4, s.color);
  if (s.createdAt != null) head.setUint64(20, s.createdAt!, Endian.little);

  final body = <int>[...head.buffer.asUint8List()];
  var x = 0, y = 0, p = 0, t = 0, tx = 0, ty = 0, az = 0;
  void zig(int delta) => encodeVarint(zigzagEncode(delta), body);
  for (final sm in s.samples) {
    zig(sm.x - x);
    zig(sm.y - y);
    zig(sm.pressure - p);
    x = sm.x;
    y = sm.y;
    p = sm.pressure;
    if (!s.noTimestamp) {
      encodeVarint(sm.timestamp! - t, body, max: varintMaxTimestamp);
      t = sm.timestamp!;
    }
    if (s.hasTilt) {
      zig(sm.tiltX! - tx);
      zig(sm.tiltY! - ty);
      tx = sm.tiltX!;
      ty = sm.tiltY!;
    }
    if (s.hasAzimuth) {
      zig(sm.azimuth! - az);
      az = sm.azimuth!;
    }
  }
  return Uint8List.fromList(body);
}

Uint8List _encodeShape(OnfShape s) {
  final g = s.geometry;
  final (shapeType, params) = switch (g) {
    OnfEllipse() => (1, 18),
    OnfRectangle() => (2, 18),
    OnfLine() => (3, 16),
    OnfTriangle() => (4, 24),
  };
  final base = s.createdAt != null ? 24 : 16;
  final bd = ByteData(base + 2 + params)
    ..setUint32(0, s.strokeId, Endian.little)
    ..setUint16(8, s.toolType, Endian.little)
    ..setUint16(10, s.baseWidth, Endian.little)
    ..setUint16(12, s.createdAt != null ? _flagHasCreatedAt : 0, Endian.little)
    ..setUint16(14, s.layer, Endian.little)
    ..setUint16(base, shapeType, Endian.little);
  _putColor(bd, 4, s.color);
  if (s.createdAt != null) bd.setUint64(16, s.createdAt!, Endian.little);
  final o = base + 2;
  void i32(int off, int v) => bd.setInt32(o + off, v, Endian.little);
  switch (g) {
    case OnfEllipse():
      i32(0, g.cx);
      i32(4, g.cy);
      i32(8, g.rx);
      i32(12, g.ry);
      bd.setUint16(o + 16, g.rotation, Endian.little);
    case OnfRectangle():
      i32(0, g.cx);
      i32(4, g.cy);
      i32(8, g.width);
      i32(12, g.height);
      bd.setUint16(o + 16, g.rotation, Endian.little);
    case OnfLine():
      i32(0, g.x1);
      i32(4, g.y1);
      i32(8, g.x2);
      i32(12, g.y2);
    case OnfTriangle():
      i32(0, g.x1);
      i32(4, g.y1);
      i32(8, g.x2);
      i32(12, g.y2);
      i32(16, g.x3);
      i32(20, g.y3);
  }
  return bd.buffer.asUint8List();
}
