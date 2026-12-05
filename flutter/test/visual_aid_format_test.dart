import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:fieldwork_app/utils/visual_aid_file.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('WebP is converted into a gallery-compatible PNG', () async {
    final image = await prepareVisualAid(
        base64Decode(
            'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA'),
        'Product.jpg');
    expect(image.name, 'Product.png');
    expect(image.mime, 'image/png');
    expect(image.bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
  });
}
