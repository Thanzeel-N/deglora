import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:gal/gal.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'visual_aid_file.dart';

Future<void> _saveQueue = Future<void>.value();

/// Register the image with the photo library, not just the filesystem.
Future<String?> saveFileFromUrl(String url, String finalName) {
  // Serialize permission prompts and album creation when downloading slides.
  final save = _saveQueue.then((_) => _saveImage(url, finalName));
  _saveQueue = save.then<void>((_) {}, onError: (Object _, StackTrace __) {});
  return save;
}

Future<String?> _saveImage(String url, String finalName) async {
  final mobile = defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  if (mobile &&
      !await Gal.hasPermission(toAlbum: true) &&
      !await Gal.requestPermission(toAlbum: true)) {
    throw StateError(
        'Allow photo access in Settings to save to the ${AppConfig.appName} album.');
  }
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 30),
    receiveTimeout: const Duration(seconds: 60),
  ));
  try {
    final response = await dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final bytes = response.data;
    if (bytes == null || bytes.isEmpty) {
      throw StateError('The downloaded image is empty. Please try again.');
    }
    final image = await prepareVisualAid(bytes, finalName);
    if (!mobile) {
      final path = await FilePicker.saveFile(
        dialogTitle: 'Save visual aid',
        fileName: image.name,
        type: FileType.custom,
        allowedExtensions: [image.name.split('.').last],
        lockParentWindow: true,
      );
      if (path == null) return null;
      await File(path).writeAsBytes(image.bytes, flush: true);
      return path;
    }
    final name = image.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    await Gal.putImageBytes(image.bytes,
        album: AppConfig.appName,
        name: '${name}_${DateTime.now().microsecondsSinceEpoch}');
    return 'Photos / Gallery → ${AppConfig.appName}';
  } on GalException catch (error) {
    throw StateError(error.type.message);
  } finally {
    dio.close();
  }
}
