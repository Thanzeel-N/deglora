// Web implementation using window.localStorage.
// ignore: avoid_web_libraries_in_flutter
import 'dart:html' as html;

void webWrite(String key, String value) {
  html.window.localStorage[key] = value;
}

String? webRead(String key) {
  return html.window.localStorage[key];
}

void webDelete(String key) {
  html.window.localStorage.remove(key);
}

void webClear() {
  html.window.localStorage.clear();
}
