# Native streaming probe

Install the [native prerequisites](../../packages/gstreamer_flutter/README.md), then run `flutter run -d windows` or `flutter run -d linux` in this directory. Start with the local H.264 sample to check decoder and texture support. For a live test, choose **Connect to Selkies**, enter the full WebSocket endpoint, supply the credentials and select the matching host transport.

WebSockets are the default. The WebRTC option connects to the signaling endpoint on the same host. The probe never switches the server's transport. For remote playback use TLS. The probe permits plaintext only on numeric loopback addresses.

## Reproducible checks

Use only disposable controller sessions. The live WebSocket check sends input and reconnects. Set credentials in the current process environment rather than a command argument.

| Windows command | Requirements |
| --- | --- |
| `flutter test integration_test/playback_test.dart -d windows` | H.264 hardware and software decoders, Opus |
| `flutter test integration_test/host_test.dart -d windows` | `VNVAULT_TEST_HOST`, `SELKIES_USER`, `SELKIES_PASSWORD` |
| `flutter test integration_test/webrtc_test.dart -d windows` | `VNVAULT_TEST_RTC` and either the same Basic variables or `SELKIES_TOKEN`, a WebRTC host with reachable ICE candidates |

Use `-d linux` for the Linux runner. Both host variables accept a full `wss://host/api/websockets` URL. The tests skip when their host variable is unset.

## Comparing Wi-Fi sessions

Use the same host, device, screen size and access point. Repeat a still scene, scrolling dialogue, an animated transition and a movie on each transport. For WebSockets record the sampled incoming bitrate, compressed video and audio queue depths and cumulative rejected packets. For WebRTC record inbound RTP payload bitrate, dropped frames and concealed audio samples where the platform reports them. Protocol counters measure different stages and exclude some network overhead.

Measure input-to-display delay and audio/video drift against a shared external reference. Repeat with each supported host audio frame duration. Record the decoder, display refresh, signal strength, interruptions and device power draw. Keep all recordings and logs free of credentials and private media. The live status counters alone cannot establish latency or lip sync.
