import 'package:fieldwork_app/core/config/app_config.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gal/gal_platform_interface.dart';
import 'package:fieldwork_app/utils/download_helper_io.dart';
import 'package:file_picker/file_picker.dart';
// The plugin exposes its testing interface from src.
// ignore: implementation_imports
import 'package:file_picker/src/platform/file_picker_platform_interface.dart';
import 'package:fieldwork_app/utils/visual_aid_file.dart';
import 'package:fieldwork_app/utils/visual_aids.dart';

class FakePicker extends FilePickerPlatform {
  String? path;
  String? suggestedName;
  @override
  Future<String?> saveFile(
      {String? dialogTitle,
      String? fileName,
      String? initialDirectory,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
      Uint8List? bytes,
      bool lockParentWindow = false}) async {
    suggestedName = fileName;
    return path;
  }
}

final class FakeGallery extends GalPlatform {
  bool permitted = true;
  final albums = <String?>[];
  final images = <Uint8List>[];
  Completer<void>? saveFinished;

  @override
  Future<bool> hasPermission({bool toAlbum = false}) async {
    expect(toAlbum, isTrue);
    return permitted;
  }

  @override
  Future<bool> requestPermission({bool toAlbum = false}) async => permitted;

  @override
  Future<void> putImageBytes(Uint8List bytes,
      {String? album, required String name}) async {
    expect(name.endsWith('.jpg'), isFalse);
    albums.add(album);
    images.add(bytes);
    if (saveFinished != null) await saveFinished!.future;
  }
}

void main() {
  late HttpServer server;
  late FakeGallery gallery;
  late GalPlatform original;
  late String url;
  late FilePickerPlatform originalPicker;
  late FakePicker picker;
  final bytes = [137, 80, 78, 71, 13, 10, 26, 10];

  setUp(() async {
    originalPicker = FilePickerPlatform.instance;
    picker = FakePicker();
    FilePickerPlatform.instance = picker;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    original = GalPlatform.instance;
    gallery = FakeGallery();
    GalPlatform.instance = gallery;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.uri.path != '/empty') request.response.add(bytes);
      await request.response.close();
    });
    url = 'http://127.0.0.1:${server.port}/visual';
  });

  tearDown(() async {
    FilePickerPlatform.instance = originalPicker;
    await server.close(force: true);
    GalPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
  });

  test('waits for album save and preserves original image bytes', () async {
    gallery.saveFinished = Completer<void>();
    var finished = false;
    final saving =
        saveFileFromUrl(url, 'Product.jpg').then((_) => finished = true);
    while (gallery.images.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(finished, isFalse);
    expect(gallery.albums, [AppConfig.appName]);
    expect(gallery.images.single, bytes);
    gallery.saveFinished!.complete();
    await saving;
    expect(finished, isTrue);
  });

  test('permission denial does not save and next download can succeed',
      () async {
    gallery.permitted = false;
    await expectLater(saveFileFromUrl(url, 'Product.jpg'), throwsStateError);
    expect(gallery.images, isEmpty);
    gallery.permitted = true;
    await saveFileFromUrl(url, 'Product.jpg');
    expect(gallery.albums, [AppConfig.appName]);
  });

  test('empty download is not reported as saved to album', () async {
    await expectLater(
        saveFileFromUrl(url.replaceFirst('/visual', '/empty'), 'Product.jpg'),
        throwsStateError);
    expect(gallery.images, isEmpty);
  });

  test('desktop saves actual image bytes with matching extension', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final dir = await Directory.systemTemp.createTemp('visual_aid_test_');
    try {
      picker.path = '${dir.path}/Product.png';
      expect(await saveFileFromUrl(url, 'Product.jpg'), picker.path);
      expect(picker.suggestedName, 'Product.png');
      expect(await File(picker.path!).readAsBytes(), bytes);
      expect(gallery.images, isEmpty);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('desktop cancellation is not reported as saved', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(await saveFileFromUrl(url, 'Product.jpg'), isNull);
    expect(gallery.images, isEmpty);
  });

  test('HTML error pages cannot be saved as visual aid images', () async {
    await expectLater(
        prepareVisualAid('<html>Error</html>'.codeUnits, 'Product.jpg'),
        throwsStateError);
  });

  test('empty or invalid albums fall back to the legacy image', () {
    for (final entries in [
      [],
      [
        {'image_url': ''}
      ],
      [null]
    ]) {
      expect(
          productVisualAids(
                  {'visual_aids': entries, 'visual_aid_url': 'legacy.png'})
              .single['image_url'],
          'legacy.png');
    }
    expect(
        productVisualAids({
          'visual_aids': [
            {'image_url': 'one.png'},
            {'image_url': 'one.png'},
            {'url': 'two.png'}
          ]
        }).map((a) => a['image_url']),
        ['one.png', 'two.png']);
  });
}
