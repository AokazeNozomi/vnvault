# gstreamer_flutter

A Flutter plugin for live H.264 and Opus packets. Dart controls the player over a method channel and passes compressed packets through a small C ABI. Native GStreamer appsrc elements feed the decoders directly, without a browser, media container or remuxing step.

## Native prerequisites

Use GStreamer 1.22 or later with the app, video, H.264 parser, video conversion, Opus, audio conversion, resampling and audio output plugins. Install the libav plugin for explicit software playback. The workspace does not redistribute GStreamer.

- **Windows x64** — Install matching [MSVC runtime and development packages](https://gstreamer.freedesktop.org/download/). Set `GSTREAMER_1_0_ROOT_MSVC_X86_64` to the directory containing `include`, `lib` and `bin`. Add its `bin` directory to `PATH` before starting Flutter. Hardware playback needs `d3d11h264dec`.
- **Linux and SteamOS** — Build with GTK 3 and the development packages that expose `gstreamer-1.0`, `gstreamer-app-1.0` and `gstreamer-video-1.0` to pkg-config. Hardware playback needs the GStreamer VA plugin, a working VA-API driver and access to the GPU render node. Verify `gst-inspect-1.0 vah264dec` in the same runtime as the application.
- **iOS and iPadOS** — Experimental CocoaPods adapter targeting iOS 17+. A host app must link the GStreamer iOS framework, set the `GST_IOS_FRAMEWORK` build setting to its framework directory and initialize its static plugins before opening a player. The hardware path selects `vtdec_hw`. Packaging and device playback are unverified. The desktop probe has no iOS runner.

Check `gst-inspect-1.0 h264parse`, `gst-inspect-1.0 opusdec`, `gst-inspect-1.0 avdec_h264` and the platform hardware decoder before running the integration tests.

## Packet API

Open one player per Flutter engine. Hardware is the default. Pass `software: true` to explicitly select `avdec_h264` or `audio: false` for video-only sessions.

```dart
final player = await PacketPlayer.open();
final video = PacketVideo(player: player); // Place in a bounded widget.
```

- Call `pushVideo` with one Annex B H.264 access unit per call. Start at a keyframe with SPS and PPS. The maximum input size is 8 MiB.
- Call `pushAudio` with one raw stereo Opus packet at 48 kHz. Strip all transport headers first.
- Both methods copy the packet before returning. A `false` result means the input queue is full. Pause the producer and retry in order, or resume video at a new keyframe.
- Omit `pts` to timestamp on arrival. Explicit timestamps are relative to the pipeline clock. Video displays immediately, so timestamps alone do not guarantee audio/video synchronization.
- Poll `await player.decodedFrames` for video progress and asynchronous pipeline errors. Remove the widget and `await player.close()` before replacing the session.

The player keeps the latest decoded frame in a native pixel buffer. There is a CPU copy even with hardware decoding. Decoded pixels never cross into Dart. The [desktop probe](../../apps/stream_probe/lib/main.dart) shows the lifecycle.

After editing `native/packet.h`, regenerate bindings from this package with `dart run ffigen --config ffigen.yaml` and a local libclang installation.
