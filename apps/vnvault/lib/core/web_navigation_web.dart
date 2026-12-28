import 'dart:js_interop';

@JS('window.location.assign')
external void _locationAssign(String url);

bool assignLocation(String url) {
  try {
    _locationAssign(url);
    return true;
  } on Object {
    return false;
  }
}
