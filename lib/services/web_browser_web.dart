import 'dart:js_interop';

@JS('window.location')
external _JsLocation get _location;

extension type _JsLocation(JSObject _) implements JSObject {
  external void assign(String url);
  external String get pathname;
  external String get search;
}

@JS('window.history')
external _JsHistory get _history;

extension type _JsHistory(JSObject _) implements JSObject {
  external void replaceState(JSAny? data, String title, String url);
}

void defaultWebNavigateToUrl(String url) {
  _location.assign(url);
}

void defaultClearWebUrlFragment() {
  final cleanUrl = '${_location.pathname}${_location.search}';
  _history.replaceState(null, '', cleanUrl.isEmpty ? './' : cleanUrl);
}
