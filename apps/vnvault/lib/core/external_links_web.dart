import 'dart:js_interop';

@JS('window.open')
external JSAny? _windowOpen(String url, String target, String features);

Future<bool> launchExternalHttpsUrl(Uri uri) async {
  try {
    _windowOpen(uri.toString(), '_blank', 'noopener,noreferrer');
    return true;
  } on Object {
    return false;
  }
}
