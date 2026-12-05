import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'download_helper_stub.dart'
    if (dart.library.io) 'download_helper_io.dart'
    if (dart.library.html) 'download_helper_web.dart';

String cleanProductName(String? name, {int? slideNumber, int? totalSlides}) {
  var base = (name ?? 'Visual_Aid')
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '')
      .replaceAll(' ', '_');
  if (base.isEmpty) base = 'Visual_Aid';
  if (slideNumber != null && totalSlides != null && totalSlides > 1) {
    return '${base}_Slide_$slideNumber.jpg';
  }
  return '$base.jpg';
}

bool _downloading = false;

Future<void> downloadVisualAid(
  BuildContext context,
  String? url, {
  String? productName,
  int? slideIndex,
  int? totalSlides,
  String? customFileName,
}) =>
    downloadVisualAids(context, [url ?? ''],
        productName: productName,
        fileNames: [
          customFileName ??
              cleanProductName(productName,
                  slideNumber: slideIndex == null ? null : slideIndex + 1,
                  totalSlides: totalSlides)
        ]);

/// One sequential operation and one completion summary for an entire album.
Future<void> downloadVisualAids(
  BuildContext context,
  List<String> urls, {
  String? productName,
  List<String>? fileNames,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  if (_downloading) {
    return;
  }
  if (urls.isEmpty || urls.every((url) => url.trim().isEmpty)) {
    messenger.showSnackBar(
        const SnackBar(content: Text('No visual aids to download.')));
    return;
  }
  _downloading = true;
  var saved = 0;
  var failed = 0;
  var cancelled = false;
  String? destination;
  String? error;
  try {
    for (var i = 0; i < urls.length; i++) {
      if (!messenger.mounted) break;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(SnackBar(
        duration: const Duration(days: 1),
        content: Row(children: [
          const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(
              child:
                  Text('Downloading visual aid ${i + 1} of ${urls.length}…')),
        ]),
      ));
      try {
        destination = await saveFileFromUrl(
            urls[i].trim(),
            fileNames?[i] ??
                cleanProductName(productName,
                    slideNumber: i + 1, totalSlides: urls.length));
        if (destination == null) {
          cancelled = true;
          break;
        }
        saved++;
      } catch (e) {
        failed++;
        error = e.toString().split('\n').first;
      }
    }
  } finally {
    _downloading = false;
    if (messenger.mounted) {
      messenger.hideCurrentSnackBar();
      final message = failed > 0
          ? '$saved of ${urls.length} saved. $failed failed. $error'
          : cancelled
              ? 'Download cancelled. $saved saved.'
              : kIsWeb
                  ? '$saved download(s) sent to your browser. Check Downloads.'
                  : '$saved visual aid(s) saved to $destination';
      messenger.showSnackBar(SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 6),
          backgroundColor: failed > 0 ? Colors.red.shade700 : null));
    }
  }
}
