# selkies_dart

This Dart library connects to Selkies 2.3.1 using WebSockets, requests 1280×800 H.264 at 30 fps by default and parses full-frame H.264 and stereo Opus. It has no Flutter dependency.

## Connect

Pass `frameRate: SelkiesFrameRate.fps60` to `SelkiesSession.connect` to request 60 fps. A WebRTC peer can send `selkiesVideoSettings(webRtc: true, frameRate: rate)` over its control channel when it opens. The host may enforce a lower rate.

Use `SelkiesSession.connect` with the full `wss://host/api/websockets` endpoint, a session token or Basic credentials and a synchronous `accept` callback. For local tests only, plain WebSockets are accepted on numeric loopback addresses. Redirects, query parameters, URL credentials and fragments are rejected. Never use a server master token as a session token.

Return false from the callback if the decoder cannot accept a packet. A refused video frame requests a new keyframe and skips dependent frames. The client acknowledges received frames, including during still scenes. Use `controls.key` and `controls.pointer` for X11 input and `controls.releaseInput` on focus loss. The server enforces actual control privileges. Legacy mode assumes a controller until told otherwise.

Pass a fresh `SelkiesConnectionAttempt` as `attempt` to either WebSocket or WebRTC signaling `connect`. Call `attempt.cancel()` if the user locks or leaves while the upgrade is pending. Close the returned session on disconnect and observe `SelkiesSession.done` for termination. Use a fresh connection and decoder for each attachment. See the [Flutter probe](../../apps/stream_probe/lib/remote_view.dart) for an example.

For a command-line smoke test, set process environment variables `SELKIES_USER` and `SELKIES_PASSWORD` or `SELKIES_TOKEN`. Run `dart run tool/check_host.dart wss://host/api/websockets` from this package against a disposable controller session. The check connects twice and requires three frames each time.

## Testing a controller handoff

Only run this check against a disposable fixture with a clickable marker at the center. From the repository root, start `dart run packages/selkies_dart/tool/check_handoff_controller.dart wss://host/api/websockets` with redirected standard input. Wait for `ready`, then write one short-lived controller grant and a newline to the pipe. Keep the grant out of terminal history, process arguments and logs.

The helper requires an explicit input grant and at least three H.264 packets. On the first connection it sends one center click before it prints `attached`. Write `detach` and wait for `closed`. Confirm suspension and credential revocation on the host. After the other client detaches, write a fresh grant to connect again without a second click. Write `stop` or close the pipe to exit. A rejected grant or protocol failure prints `failed` and exits with a nonzero status.

The helper checks controller access and media delivery. Verify the visible marker and rendered video separately on the receiving device.

## WebRTC and input

Use `SelkiesSignaling.connect` for an explicitly selected WebRTC session. Pass the WebSocket endpoint above or its sibling `/api/webrtc/signaling/`. The host must already be running in WebRTC mode. The signaling connection carries HELLO, SESSION and peer-scoped SDP and ICE messages. The application supplies its own WebRTC peer. Run `dart run tool/check_webrtc.dart wss://host/api/websockets` to inspect whether the host offers video. This test ends before media negotiation.

`SelkiesControls` implements the common keyboard, pointer and controller protocol. It exposes one standard gamepad in slot zero with four axes and seventeen buttons. Grant input only on an authorized connection. Call `heartbeat` while attached, `releaseInput` on focus loss and `unplug` on controller removal. The WebSocket session manages the heartbeat and access state for you.

The first picture has a separate `startupTimeout` of 30 seconds after upgrade for cold encoder initialization. If video is rejected under backpressure or the host resets its pipeline, the session discards dependent frames and requests a new keyframe. Each recovery attempt has a `keyframeTimeout` of 15 seconds. Repeated drops never extend the current deadline. If the decoder buffers the first frame of a still scene, use the rate-limited `requestKeyframe()` to prompt a refresh. Healthy static pictures may remain idle. `droppedVideoFrames`, `droppedAudioPackets`, `keyframeRequests` and `waitingForKeyframe` expose separate signals.

If a decoder rejects video after playback begins, the client can request a keyframe and retry twice at 300 ms intervals while unusable pictures keep arriving. It then backs off to one request per second. This stays above the [Selkies 2.3.1 request interval](https://github.com/selkies-project/selkies/blob/2.3.1/crates/selkies/src/ws/server.rs#L627-L655). Cold starts and ordinary idle refreshes keep the one-second limit. No retry extends the recovery deadline.

For a buffered picture after a fresh key or button press, `requestKeyframe(afterPress: true)` shares the 300 ms recovery limit. A rate-limited call returns the remaining cooldown. Recheck that the same picture is still pending before retrying. A held button cannot repeatedly shorten the cooldown.

`droppedVideoFrames` is the sum of `rejectedVideoFrames` declined by the consumer and `skippedDeltaFrames` withheld while waiting for a keyframe. `maxVideoGapMs` measures the longest completed gap between whole H.264 frames. `videoIdleMs` measures the current gap. A still image can increase either value, even on a healthy connection.

Revoking control sends best-effort releases and clears the local state. An explicit host verdict takes priority over another legacy mode announcement. A host must also neutralize input when a transport disappears before releases can arrive.

## Parser only

Create a `SelkiesMediaParser` per connection. Pass complete binary WebSocket messages to `add` in order. The parser returns an `H264Frame`, an `OpusPacket` or `null` for a non-media message or pending fragment. Treat input and output bytes as immutable because a packet can reference the original message.

The parser reassembles fragmented video, allows complete audio packets between fragments and strips redundant Opus blocks. The optional audio timestamp counts samples. It needs a clock origin and wrap handling before use as a playback timestamp.

When sound stops, [Selkies 2.3.1 marks the pause](https://github.com/selkies-project/selkies/blob/2.3.1/crates/pcmflux/src/lib.rs#L1891-L1912) with `[0x01, 0x80]`. The parser returns `null` for that empty marker. Let queued audio play out. A following `OpusPacket` with `quiet == true` can still carry the end of the sound and must be decoded.

Messages and assembled frames are capped at 8 MiB. Reject malformed input and unsupported JPEG or tile modes by handling `FormatException`. Call `reset()` at disconnect to discard pending fragments.
