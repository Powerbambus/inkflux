// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Unsigned LEB128 varints and zigzag mapping (spec Section 2.3.2, 7.5.3,
/// Appendix A). All arithmetic uses 64-bit signed Dart ints.
library;

/// Largest value of a full-range varint (2^33 - 1).
const int varintMax = 8589934591;

/// Largest value of a `timestamp` varint (2^32 - 1).
const int varintMaxTimestamp = 4294967295;

/// Thrown when a varint is malformed (Section 2.3.2).
class VarintException implements Exception {
  VarintException(this.message);
  final String message;

  @override
  String toString() => 'VarintException: $message';
}

/// Maps a signed value to an unsigned one (Section 7.5.3).
int zigzagEncode(int n) => (n << 1) ^ (n >> 63);

/// Inverse of [zigzagEncode].
int zigzagDecode(int n) => (n >>> 1) ^ -(n & 1);

/// Appends the canonical LEB128 encoding of [value] to [out].
void encodeVarint(int value, List<int> out, {int max = varintMax}) {
  if (value < 0 || value > max) {
    throw RangeError.range(value, 0, max, 'value');
  }
  var v = value;
  while (v > 0x7F) {
    out.add((v & 0x7F) | 0x80);
    v >>= 7;
  }
  out.add(v);
}

/// Result of [decodeVarint].
typedef VarintResult = ({int value, int next});

/// Decodes a varint at [offset] in [data] (Appendix A.2).
///
/// Throws [VarintException] if the data ends inside the varint, the varint is
/// longer than 5 bytes, not canonical, or larger than [max].
VarintResult decodeVarint(
  List<int> data,
  int offset, {
  int max = varintMax,
  int end = -1,
}) {
  final limit = end < 0 ? data.length : end;
  var result = 0;
  for (var i = 0; i < 5; i++) {
    if (offset + i >= limit) {
      throw VarintException('data ends inside a varint');
    }
    final byte = data[offset + i];
    result |= (byte & 0x7F) << (7 * i);
    if (byte & 0x80 == 0) {
      if (i > 0 && byte == 0) {
        throw VarintException('varint is not canonical');
      }
      if (result > max) {
        throw VarintException('varint value $result exceeds maximum $max');
      }
      return (value: result, next: offset + i + 1);
    }
  }
  throw VarintException('continuation bit set on the fifth byte');
}
