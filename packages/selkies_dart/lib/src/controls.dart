import 'dart:convert';

/// Shared keyboard, mouse and standard controller wire protocol.
final class SelkiesControls {
  SelkiesControls(this._send);
  final void Function(String) _send;
  final _keys = <int>{};
  int _x = 0, _y = 0, _mask = 0;
  int _presses = 0, _padButtons = 0;
  bool _pad = false;
  bool _allowed = false;
  bool get hasInput => _allowed;
  int _inputGeneration = 0;

  /// Changes when held input is cleared. A gesture from a previous owner
  /// must not be interpreted as a fresh press after a new grant.
  int get inputGeneration => _inputGeneration;

  /// Counts new key and button presses for distinguishing dialogue advances
  /// from replies to a still-frame refresh. Excludes repeats and axis motion.
  int get presses => _presses;
  int width = 1280;
  int height = 800;

  void grant(bool allowed) {
    // Give the host a chance to neutralize a held button before dropping
    // local ownership. The host still owns cleanup on abrupt network loss.
    if (!allowed && _allowed) {
      _allowed = false;
      _release(send: true);
    } else {
      _allowed = allowed;
    }
  }

  void heartbeat() {
    if (!_allowed) return;
    if (_keys.isNotEmpty) _send('kh,${_keys.join(',')}');
    if (_pad) _send('js,h,0');
  }

  void key(int keysym, {required bool down}) {
    if (!_allowed || keysym <= 0 || keysym > 0x1fffffff) return;
    if (down ? _keys.add(keysym) : _keys.remove(keysym)) {
      if (down) _presses++;
      _send('${down ? "kd" : "ku"},$keysym');
    }
  }

  /// Coordinates in physical video pixels, X11 left/middle/right bits.
  void pointer(int x, int y, int buttons) {
    if (!_allowed || width < 1 || height < 1) return;
    _x = x.clamp(0, width - 1);
    _y = y.clamp(0, height - 1);
    if ((buttons & 7 & ~_mask) != 0) _presses++;
    _mask = buttons & 7;
    _send('m,$_x,$_y,$_mask,0');
  }

  /// Browser standard layout, triggers are analog buttons 6 and 7.
  void gamepad(int index, double value, {bool axis = false}) {
    if (!_allowed || !value.isFinite || index < 0 || index >= (axis ? 4 : 17)) {
      return;
    }
    if (!_pad) {
      final name = base64.encode(utf8.encode('Standard Gamepad'));
      _send('js,c,0,$name,4,17');
      _pad = true;
    }
    if (!axis) {
      final bit = 1 << index;
      if (value >= 0.5 && (_padButtons & bit) == 0) _presses++;
      _padButtons = value >= 0.5 ? _padButtons | bit : _padButtons & ~bit;
    }
    _send(
      'js,${axis ? "a" : "b"},0,$index,${value.clamp(axis ? -1.0 : 0.0, 1.0)}',
    );
  }

  void unplug() {
    final hadPad = _pad;
    _pad = false;
    _padButtons = 0;
    if (hadPad && _allowed) _send('js,d,0');
  }

  void releaseInput() => _release(send: _allowed);

  void _release({required bool send}) {
    _inputGeneration++;
    final hadMask = _mask != 0;
    final x = _x;
    final y = _y;
    final hadKeys = _keys.isNotEmpty;
    final hadPad = _pad;
    _mask = 0;
    _keys.clear();
    _pad = false;
    _padButtons = 0;
    if (!send) return;
    if (hadMask && width >= 1 && height >= 1) {
      _send('m,${x.clamp(0, width - 1)},${y.clamp(0, height - 1)},0,0');
    }
    if (hadKeys) _send('kr');
    if (hadPad) _send('js,d,0');
  }
}
