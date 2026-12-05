import 'dart:typed_data';
import 'dart:ui' as ui;

/// Keep the saved extension in sync with the image, and make WebP gallery-safe.
Future<({Uint8List bytes, String name, String mime})> prepareVisualAid(
    List<int> data, String requestedName) async {
  var bytes = Uint8List.fromList(data);
  bool starts(List<int> signature) =>
      bytes.length >= signature.length &&
      List.generate(signature.length, (i) => bytes[i] == signature[i])
          .every((v) => v);
  String extension;
  String mime;
  if (starts([137, 80, 78, 71, 13, 10, 26, 10])) {
    extension = 'png';
    mime = 'image/png';
  } else if (starts([255, 216, 255])) {
    extension = 'jpg';
    mime = 'image/jpeg';
  } else if (starts([71, 73, 70, 56])) {
    extension = 'gif';
    mime = 'image/gif';
  } else if (bytes.length >= 12 &&
      starts([82, 73, 70, 70]) &&
      String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP') {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final png =
            await frame.image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw StateError('Unable to convert this visual aid.');
        bytes = png.buffer.asUint8List();
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
    extension = 'png';
    mime = 'image/png';
  } else {
    throw StateError('The download is not a supported image. Please retry.');
  }
  var name = requestedName
      .replaceAll(RegExp(r'\.[^.]+$'), '')
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '')
      .trim();
  if (name.isEmpty) name = 'Visual_Aid';
  if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$', caseSensitive: false)
      .hasMatch(name)) {
    name = '_$name';
  }
  return (bytes: bytes, name: '$name.$extension', mime: mime);
}
