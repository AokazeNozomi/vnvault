import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

void main() {
  test('only fresh, authorized key and button presses advance playback', () {
    final controls = SelkiesControls((_) {});
    controls
      ..key(32, down: true)
      ..pointer(1, 2, 1)
      ..gamepad(0, 1);
    expect(controls.presses, 0);

    controls.grant(true);
    for (var i = 0; i < 10; i++) {
      controls
        ..key(32, down: true)
        ..pointer(i, i, 1)
        ..gamepad(0, 1)
        ..gamepad(1, 0.9, axis: true)
        ..heartbeat();
    }
    expect(controls.presses, 3);
    controls
      ..key(32, down: false)
      ..pointer(1, 2, 0)
      ..gamepad(0, 0)
      ..key(32, down: true)
      ..pointer(1, 2, 1)
      ..gamepad(0, 1);
    expect(controls.presses, 6);
    controls
      ..releaseInput()
      ..gamepad(0, 1);
    expect(controls.presses, 7);
  });
}
