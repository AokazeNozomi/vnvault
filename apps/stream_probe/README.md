# Native streaming probe

Install the [native prerequisites](../../packages/gstreamer_flutter/README.md), then run `flutter run -d windows` or `flutter run -d linux` in this directory. Start with the local H.264 sample to check decoder and texture support. For a live test, choose **Connect to Selkies**, enter the full WebSocket endpoint, supply the credentials and select the matching host transport.

WebSockets are the default. The WebRTC option connects to the signaling endpoint on the same host. The probe never switches the server's transport. For remote playback use TLS. The probe permits plaintext only on numeric loopback addresses.

## Reproducible checks

On Windows, run the following commands from the repository root in PowerShell 7 with Flutter 3.50.4 and Visual Studio's Desktop development with C++ workload. Set `GSTREAMER_1_0_ROOT_MSVC_X86_64` to the GStreamer 1.26.11 MSVC x64 SDK. If the runtime is installed separately, put its `bin` on PATH.

~~~powershell
./tool/test-stream-windows.ps1
~~~

The [test script](../../tool/test-stream-windows.ps1) copies only the plugins in the [release manifest](../../tool/package-runtime.json) into a temporary directory and uses a fresh registry. This avoids a startup stall observed when scanning the full SDK. It restores the shell settings on exit. Tests still use the SDK libraries. The [package checks](../../tool/package-desktop.md) independently check the extracted release.

The script resolves locked dependencies in the probe and uses the [verified WebRTC SDK](../../tool/package-webrtc.ps1) if `FLUTTER_WEBRTC_LIBWEBRTC_DIR` is unset. For concurrent builds, resolve the probe first, set that variable to an existing verified SDK and add `-NoPub`.

Use only disposable controller sessions. The live WebSocket check sends input and reconnects. Set credentials in the current process environment. Select the transport on the host before each live test.

| Windows command from the repository root | Requirements |
| --- | --- |
| `./tool/test-stream-windows.ps1` | H.264 hardware and software decoders, silent Opus |
| `./tool/test-stream-windows.ps1 -Test WebSocket` | `VNVAULT_TEST_HOST`, `SELKIES_USER`, `SELKIES_PASSWORD` |
| `./tool/test-stream-windows.ps1 -Test WebRTC` | `VNVAULT_TEST_RTC` and either the same Basic variables or `SELKIES_TOKEN`, a WebRTC host with reachable ICE candidates |

Both host variables accept a full `wss://host/api/websockets` URL. The script rejects missing credentials for selected live tests. On Linux, run `flutter test integration_test/playback_test.dart -d linux` in this directory. Substitute `host_test.dart` or `webrtc_test.dart` for a live check. Direct Flutter runs skip live tests without a host variable.

## Comparing Wi-Fi sessions

Use the same host, device, screen size and access point. Repeat a still scene, scrolling dialogue, an animated transition and a movie on each transport. For WebSockets record the sampled incoming bitrate, compressed video and audio queue depths and cumulative rejected packets. For WebRTC record inbound RTP payload bitrate, dropped frames and concealed audio samples where the platform reports them. Protocol counters measure different stages and exclude some network overhead.

Measure input-to-display delay and audio/video drift against a shared external reference. Repeat with each supported host audio frame duration. Record the decoder, display refresh, signal strength, interruptions and device power draw. Keep all recordings and logs free of credentials and private media. The live status counters alone cannot establish latency or lip sync.
