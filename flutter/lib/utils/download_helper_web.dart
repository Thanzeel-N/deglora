// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'package:dio/dio.dart';
import 'visual_aid_file.dart';

Future<String?> saveFileFromUrl(String url, String finalName) async {
  final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 60)));
  try {
    // Fetch as blob to force browser download dialog even for cross-origin media
    final response = await dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    final image = await prepareVisualAid(response.data ?? [], finalName);
    final blob = html.Blob([image.bytes], image.mime);
    final blobUrl = html.Url.createObjectUrlFromBlob(blob);
    final anchor = html.AnchorElement(href: blobUrl)
      ..setAttribute('download', image.name)
      ..style.display = 'none';
    html.document.body?.children.add(anchor);
    anchor.click();
    html.document.body?.children.remove(anchor);
    Future<void>.delayed(
        const Duration(seconds: 30), () => html.Url.revokeObjectUrl(blobUrl));
    return 'Browser downloads';
  } finally {
    dio.close();
  }
}
