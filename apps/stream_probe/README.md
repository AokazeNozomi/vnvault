# Native streaming probe

Install the [native prerequisites](../../packages/gstreamer_flutter/README.md), then run `flutter run -d windows` or `flutter run -d linux` in this directory. Start with the local H.264 sample to check decoder and texture support. For a live test, choose **Connect to Selkies**, enter the full WebSocket endpoint, supply the credentials and select the matching host transport.

WebSockets are the default. The WebRTC option connects to the signaling endpoint on the same host. The probe never switches the server's transport. For remote playback use TLS. The probe permits plaintext only on numeric loopback addresses.

The probe requests 30 fps. Launch the packaged probe with `--60-fps` for a 60 fps request, or set `VNVAULT_TEST_60_FPS=1` before running either live integration test. The connection screen shows the requested rate. Keep the host configuration fixed and allow both rates when comparing them.

For disposable hosts with audio disabled, set `VNVAULT_TEST_NO_AUDIO=1` before either live integration test. This records a video-only run. Leave the variable unset for audio verification. Linux WebRTC still requires a working PulseAudio or PipeWire Pulse service.

## Reproducible checks

On Windows, run the following commands from the repository root in PowerShell 7 with Flutter 3.50.4 and Visual Studio's Desktop development with C++ workload. Set `GSTREAMER_1_0_ROOT_MSVC_X86_64` to the GStreamer 1.26.11 MSVC x64 SDK. If the runtime is installed separately, put its `bin` on PATH.

~~~powershell
./tool/test-stream-windows.ps1
~~~

The [test script](../../tool/test-stream-windows.ps1) copies only the plugins in the [release manifest](../../tool/package-runtime.json) into a temporary directory and uses a fresh registry. This avoids a startup stall observed when scanning the full SDK. It restores the shell settings on exit. Tests still use the SDK libraries. The [package checks](../../tool/package-desktop.md) independently check the extracted release.

The Windows playback check also builds a [native color test](../../packages/gstreamer_flutter/test/native/color_range_test.cc) that reads the same RGBA frames as the Flutter texture. It checks D3D11 and software decoding against limited-range, full-range and unspecified H.264 metadata using in-memory variants of the bundled color bars. The four variants with explicit one-slot buffering must display after a single access unit without another packet or end-of-stream. The test also verifies the exact header change and unchanged caller bytes. The test executable stays outside the app bundle.

The script resolves locked dependencies in the probe and uses the [verified WebRTC SDK](../../tool/package-webrtc.ps1) if `FLUTTER_WEBRTC_LIBWEBRTC_DIR` is unset. For concurrent builds, resolve the probe first, set that variable to an existing verified SDK and add `-NoPub`.

Use only disposable controller sessions. Both live checks click the center of the stream and hold Space through disconnect. They reconnect in the same process when using Basic credentials. The WebRTC check uses a broker token only once. Set credentials in the current process environment. Select the transport on the host before each live test.

| Windows command from the repository root | Requirements |
| --- | --- |
| `./tool/test-stream-windows.ps1` | H.264 hardware and software decoders, silent 5, 10 and 20 ms Opus packets |
| `./tool/test-stream-windows.ps1 -Test WebSocket` | `VNVAULT_TEST_HOST`, `SELKIES_USER`, `SELKIES_PASSWORD` |
| `./tool/test-stream-windows.ps1 -Test WebRTC` | `VNVAULT_TEST_RTC` and either the same Basic variables or `SELKIES_TOKEN`, a WebRTC host with reachable ICE candidates |

Both host variables accept a full `wss://host/api/websockets` URL. The script rejects missing credentials for selected live tests. On Linux, run `flutter test integration_test/playback_test.dart -d linux` in this directory. Substitute `host_test.dart` or `webrtc_test.dart` for a live check. Direct Flutter runs skip live tests without a host variable.

The playback test uses [single-frame Opus packets](https://www.rfc-editor.org/rfc/rfc6716.html#section-3.1) to check that the compressed audio queue drains and video continues at each packet duration. It cannot establish the host's packet duration, audible playback or audio/video timing.

## Comparing Wi-Fi sessions

Use the same host, device, screen size and access point. Repeat a still scene, scrolling dialogue, an animated transition and a movie on each transport. For WebSockets record the sampled incoming bitrate, compressed video and audio queue depths and cumulative rejected packets. For WebRTC record inbound RTP payload bitrate, dropped frames and concealed audio samples where the platform reports them. Protocol counters measure different stages and exclude some network overhead.

Measure input-to-display delay and audio/video drift against a shared external reference. Repeat with each supported host audio frame duration. Record the decoder, display refresh, signal strength, interruptions and device power draw. Keep all recordings and logs free of credentials and private media. The live status counters alone cannot establish latency or lip sync.

### Capturing comparison data

The report separates `requestedFps` from `meanDecodedFps`, which counts decoded frames per second between the first and last retained samples. A host cap or a still image may lower the latter. Older recordings omit the requested rate. Missing or reset decode counters give an unknown mean. These figures do not measure panel refresh or end-to-end delay.

WebSocket `droppedVideoFrames` combines frames refused by the full GStreamer input queue (`rejectedVideoFrames`) and dependent frames skipped while waiting for a keyframe (`skippedDeltaFrames`). The comparison reports changes in these counters across the sample window. Older recordings retain the total with unknown causes.

`maxVideoGapMs` tracks the longest completed interval between incoming whole H.264 frames on this connection, excluding startup and pipeline restarts. Even a skipped frame ends a gap. Each sample also reports `videoIdleMs`, the time since the latest frame. The comparison reports its sampled peak as `peakVideoIdleMs`. Static dialogue can raise both values. Use a continuously moving scene to investigate stalls and compare the timing with host and network evidence.

1. Set `VNVAULT_PROBE_DIRECTORY` to an existing, private absolute directory outside the checkout. Leave it unset for normal use. Only the probe writes measurements. The launcher keeps no log.
2. Connect to a disposable session in the probe. Run one workload at a fixed resolution and disconnect. Repeat on the other transport using the same host, access point, display and controller. Repeat for each supported Opus frame duration. The Windows live integration tests also write recordings when the variable is set.
3. Keep the resulting `probe-*.json` files intact. Each contains up to the latest 2,400 half-second samples and a count of older samples discarded. The records exclude endpoints, credentials, input and media. A recording starts after video appears. The comparison needs at least two samples.
4. For each run with external measurements, create an adjacent file named after the full recording filename plus `.observations.json`. For example, pair `probe-123.json` with `probe-123.json.observations.json`. The following example uses synthetic values to show the format.

```json
{
  "scene": "scroll",
  "opusMs": 5,
  "signalDbm": -55,
  "watts": 11.2,
  "refreshHz": 60,
  "audioInterruptions": 0,
  "inputToDisplayMs": [54, 67, 71, 56],
  "avOffsetMs": [-8, 12, 10]
}
```

Use `static`, `scroll`, `transition` or `movie` for the scene. Set `opusMs` to 5 or 10 after verifying the host configuration. For an actual comparison, repeat inputs across the scene and collect enough observations to estimate the tail. Enter audio minus video offsets in chronological order, with positive values for late audio. Review the entire offset series for drift.

From `apps/stream_probe` run `dart run tool/compare.dart /path/to/probe-123.json /path/to/probe-456.json`. The command prints one JSON summary per run in argument order. It reports traffic between the first and last sample, peak sampled queue depths, and counter differences within that window. Counters missing or reset during the interval have null differences. A changing resolution or mixed transport invalidates a comparison. The two video drop counters describe different stages.

`firstVideoSampleMs` measures from player creation through the first poll that sees decoded video. It includes setup and polling delay. It remains null when the original sample has been discarded. Use an external reference to measure when the display actually changes.

The optional observations add the median and nearest-rank p95 input delay, maximum absolute A/V offset, change from first to last offset, interruptions and the two proposed budget checks. For video-only runs, omit `opusMs`, `audioInterruptions` and `avOffsetMs`. Those runs report only the input budget. Inspect dropouts and trends independently. Without observations, `external` remains null. A successful command only confirms the input files were processed.
