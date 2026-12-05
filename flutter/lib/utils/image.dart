import 'package:image_picker/image_picker.dart';

final _picker = ImagePicker();

/// Picks an image and compresses it for fast transmission over low-bandwidth networks.
/// Defaults to max resolution of 1080x1080 and 70% JPEG quality (~100KB-150KB payload size).
Future<String?> pickImage({
  ImageSource source = ImageSource.gallery,
  double maxWidth = 1080,
  double maxHeight = 1080,
  int imageQuality = 70,
}) async {
  final file = await _picker.pickImage(
    source: source,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    imageQuality: imageQuality,
  );
  return file?.path;
}

Future<XFile?> pickImageFile({
  ImageSource source = ImageSource.gallery,
  double maxWidth = 1080,
  double maxHeight = 1080,
  int imageQuality = 70,
}) async {
  return await _picker.pickImage(
    source: source,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    imageQuality: imageQuality,
  );
}

Future<String?> pickFile({
  ImageSource source = ImageSource.gallery,
  double maxWidth = 1080,
  double maxHeight = 1080,
  int imageQuality = 70,
}) async {
  final file = await _picker.pickImage(
    source: source,
    maxWidth: maxWidth,
    maxHeight: maxHeight,
    imageQuality: imageQuality,
  );
  return file?.path;
}

