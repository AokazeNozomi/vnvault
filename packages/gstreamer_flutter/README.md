# gstreamer_flutter

A Flutter plugin for live H.264 and Opus packets. Dart controls the player over a method channel and passes compressed packets through a small C ABI. Native GStreamer appsrc elements feed the decoders directly, without a browser, media container or remuxing step.

## Native prerequisites

Use GStreamer 1.22 or later with the app, video, H.264 parser, video conversion, Opus, audio conversion, resampling and audio output plugins. Install the libav plugin for explicit software playback. The [Windows package](../../tool/package-desktop.md) bundles selected runtime components. Source builds need a development SDK. Linux uses system packages.

- **Windows x64** — Install matching [MSVC runtime and development packages](https://gstreamer.freedesktop.org/download/), including the codec parser headers and `gstcodecparsers-1.0.lib`. Set `GSTREAMER_1_0_ROOT_MSVC_X86_64` to the directory containing `include`, `lib` and `bin`. Add its `bin` directory to `PATH` before starting Flutter. Hardware playback needs `d3d11h264dec`.
- **Linux and SteamOS** — Build with GTK 3 and the development packages that expose `gstreamer-1.0`, `gstreamer-app-1.0`, `gstreamer-video-1.0` and `gstreamer-codecparsers-1.0` to pkg-config. Hardware playback needs the GStreamer VA plugin, a working VA-API driver and access to the GPU render node. Verify `gst-inspect-1.0 vah264dec` in the same runtime as the application.
- **iOS and iPadOS** — Experimental CocoaPods adapter targeting iOS 17+. A host app must link the GStreamer iOS framework and set the `GST_IOS_FRAMEWORK` build setting to its framework directory. The adapter registers its static plugins on the first packet player open, following the [GStreamer iOS initialization pattern](https://github.com/GStreamer/gst-docs/blob/master/examples/tutorials/xcode%20iOS/Tutorial%201/gst_ios_init.m). The hardware path selects `vtdec_hw`. Software decoding requires a framework containing libav and the `VNVAULT_GST_LIBAV` preprocessor definition on this pod. Packaging and device playback are unverified. The desktop probe has no iOS runner.

Check `gst-inspect-1.0 h264parse`, `gst-inspect-1.0 opusdec`, `gst-inspect-1.0 avdec_h264` and the platform hardware decoder before running the integration tests.

The desktop WebRTC plugin normally downloads its native SDK during CMake configuration. For parallel builds or offline use, set `FLUTTER_WEBRTC_LIBWEBRTC_DIR` to a verified, extracted SDK matching the plugin's `third_party/libwebrtc_version.ini`. This directory must contain `include/` and `lib/`. Use forward slashes on Windows. Run `flutter pub get` from the consuming app after changing native plugins so Flutter refreshes the platform registrants.

Linux WebRTC also needs `/usr/bin/pactl` and a working PulseAudio server or PipeWire Pulse service in the same user session, even for muted playback. The client checks `pactl info` before initializing the native peer because a failed audio device can abort that runtime. If the check fails, start the audio service and reconnect. WebSocket sessions do not use this check.

## Packet API

Open one player per Flutter engine. Hardware is the default. Pass `software: true` to explicitly select `avdec_h264` or `audio: false` for video-only sessions.

```dart
final player = await PacketPlayer.open();
final video = PacketVideo(player: player); // Place in a bounded widget.
```

- Call `pushVideo` with one Annex B H.264 access unit per call. Start at a keyframe with SPS and PPS. The maximum input size is 8 MiB.
- Call `pushAudio` with one raw stereo Opus packet at 48 kHz. Strip all transport headers first.
- Both methods copy the packet before returning. A `false` result means the input queue is full. Pause the producer and retry in order, or resume video at a new keyframe.
- Omit `pts` to timestamp on arrival. Explicit timestamps are relative to the pipeline clock. When audio is enabled, both sinks schedule against this clock. GStreamer selects the output device automatically. The player enables low latency on sinks that support the option, including WASAPI2. Video-only sessions present frames immediately. Arrival times include network jitter, so this does not guarantee lip sync.
- Poll `await player.decodedFrames` for video progress and asynchronous pipeline errors. Remove the widget and `await player.close()` before replacing the session.
- Use `await player.queueDepth` for the current number of compressed video and audio packets waiting for decoding. The appsrc queue limits are four video frames and twelve audio packets.

The player keeps a mapped reference to the latest tightly packed GStreamer frame until Flutter releases the snapshot. Padded rows are repacked. Hardware download, color conversion, texture uploads and the iOS pixel buffer can still require CPU copies. Decoded pixels never cross into Dart. The [desktop probe](../../apps/stream_probe/lib/main.dart) shows the lifecycle.

### H.264 color range

[Native tests](test/native/color_range_test.cc) open a fresh player for each limited, full or unspecified range fixture. Windows D3D11, SteamOS VA-API and software decoding passed these checks, including streams without a declared color matrix.

Keep the range fixed within a session, as in the [Selkies 2.3.1 8-bit 4:2:0 capture path](https://github.com/selkies-project/selkies/blob/2.3.1/crates/pixelflux/src/encoders/session.rs#L222-L231). In a synthetic test, changing only the range flag in an already playing stream left the previous black and white levels in effect. [GStreamer's H.264 parser](https://github.com/GStreamer/gstreamer/blob/1.28.5/subprojects/gst-plugins-bad/gst/videoparsers/gsth264parse.c#L2371-L2433) can skip renegotiation when only codec data changes. If a custom source changes range, reopen the player at a keyframe with fresh SPS and PPS.

## Selkies widget

Import `package:gstreamer_flutter/selkies_player.dart`. Place `SelkiesPlayer` in a bounded area, supplying a `wss://host/api/websockets` endpoint, credentials and an `onDisconnected` callback. Remove the widget on lock or logout. Give each connection a fresh key. Keep the credentials in memory.

The default transport uses the packet player above. A deliberate `webRtc: true` selection uses the native Flutter WebRTC renderer and its own codecs. The host must already serve WebRTC and expose reachable ICE candidates. The client does not switch host mode or query external STUN servers. The `software` override applies only to WebSocket playback.

`SelkiesPlayer` requests 30 fps on either transport. Pass `frameRate: SelkiesFrameRate.fps60` when attaching to request 60 fps. The host can cap the rate, and a static image may need very few frames.

### Still pages

Some D3D11 and VA-API streams hold the latest page until another picture arrives. In GStreamer 1.28.5 the H.264 decoder [sizes its decoded picture buffer from the stream](https://github.com/GStreamer/gstreamer/blob/1.28.5/subprojects/gst-plugins-bad/gst-libs/gst/codecs/gsth264decoder.c#L2316-L2329) and [skips early display when that buffer is full](https://github.com/GStreamer/gstreamer/blob/1.28.5/subprojects/gst-plugins-bad/gst-libs/gst/codecs/gsth264picture.c#L673-L688). One slot can leave a paused game showing the previous line of dialogue.

The native desktop hardware path gives the decoder a spare slot by changing `max_dec_frame_buffering` from 1 to 2 in its private copy of the sequence parameter set. It requires a single leading SPS, a normal slice header, progressive Baseline, Main or High video, at most one reference picture and explicit zero reordering. The player checks the field again after the one-bit change. Coded pictures, timing, colors and caller buffers stay intact. Software, WebRTC and Apple decoding keep their original input.

For hardware WebSocket playback, the player also checks for a buffered picture after a pause or a button press. Frames arriving within 70 ms of the first frame following a press restart the check so a picture already in flight cannot hide a new page. After 70 ms of quiet, the player requests one keyframe only if the decoder has produced a picture and still trails the accepted frame count. A new press can trigger one retry at the shared 300 ms recovery limit. Continuous video and disconnect cancel pending checks. The regular poll also checks after 500 ms of inactivity.

The reply burst cannot trigger its own refresh. A new page after a press, a separate burst, sustained playback or pipeline recovery can rearm the check. If the host ignores the request, the old page may remain visible until more video arrives.

### Input and lifecycle

The widget forwards focused keyboard, pointer, touch and standard gamepad events. The host must support a virtual controller for gamepad input. Focus loss, controller revocation and changing sessions release held inputs. A hidden or paused app closes the local attachment. Popping the playback route starts closing the attachment immediately, before the outgoing transition completes. Host-side session suspension and vault locking remain responsibilities of the launcher.

Pass an optional `onSample` callback for structured playback counters. Each `PlaybackSample` describes one attachment and excludes media, input, credentials and endpoints. Missing native counters are null. The widget does not store samples or write files. See the [probe comparison guide](../../apps/stream_probe/README.md#capturing-comparison-data) for export and external measurements.

After editing `native/packet.h`, regenerate bindings from this package with `dart run ffigen --config ffigen.yaml` and a local libclang installation.
