/// Ignore empty album entries and retain legacy product images.
List<Map<String, dynamic>> productVisualAids(Map? product) {
  final aids = <Map<String, dynamic>>[];
  final seen = <String>{};
  final raw = product?['visual_aids'];
  if (raw is List) {
    for (final aid in raw.whereType<Map>()) {
      final url = [aid['image_url'], aid['url'], aid['image']]
          .whereType<String>()
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .firstOrNull;
      if (url != null && seen.add(url)) {
        aids.add({...Map<String, dynamic>.from(aid), 'image_url': url});
      }
    }
  }
  if (aids.isEmpty) {
    final url = [product?['visual_aid_url'], product?['visual_aid']]
        .whereType<String>()
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .firstOrNull;
    if (url != null) aids.add({'image_url': url, 'caption': ''});
  }
  return aids;
}
