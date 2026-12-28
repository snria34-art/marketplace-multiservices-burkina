import 'dart:typed_data';

/// Lit un point PostGIS envoyé par la base sous forme hexadécimale (EWKB),
/// par exemple `0101000020E6100000…` pour une colonne `geography`.
/// Renvoie (latitude, longitude), ou null si ce n'est pas un point lisible.
({double lat, double lng})? parseEwkbPoint(String hex) {
  final h = hex.trim();
  if (h.length < 42 || h.length.isOdd || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(h)) {
    return null;
  }
  final bytes = Uint8List(h.length ~/ 2);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  final data = ByteData.sublistView(bytes);
  final endian = bytes[0] == 1 ? Endian.little : Endian.big;
  final type = data.getUint32(1, endian);
  const sridFlag = 0x20000000;
  if ((type & 0xFF) != 1) return null; // pas un POINT
  var offset = 5;
  if (type & sridFlag != 0) offset += 4;
  if (bytes.length < offset + 16) return null;
  final x = data.getFloat64(offset, endian);
  final y = data.getFloat64(offset + 8, endian);
  if (!x.isFinite || !y.isFinite || y.abs() > 90 || x.abs() > 180) return null;
  return (lat: y, lng: x);
}
