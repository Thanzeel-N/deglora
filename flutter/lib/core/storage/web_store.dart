// Stub for non-web platforms.
// On web, web_store_web.dart is used instead via conditional import.

void webWrite(String key, String value) {}
String? webRead(String key) => null;
void webDelete(String key) {}
void webClear() {}
