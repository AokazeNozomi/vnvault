# selkies_dart

Parses the full-frame H.264 and stereo Opus subset of the Selkies 2.3.1 binary WebSocket protocol. It has no Flutter dependency. The caller owns connection setup, authentication, codec negotiation, control messages and reconnects.

Create a `SelkiesMediaParser` per connection. Pass complete binary WebSocket messages to `add` in order. The parser returns an `H264Frame`, an `OpusPacket` or `null` for a non-media message or pending fragment. Treat input and output bytes as immutable because a packet can reference the original message.

The parser reassembles fragmented video, allows complete audio packets between fragments and strips redundant Opus blocks. The optional audio timestamp counts samples. It needs a clock origin and wrap handling before use as a playback timestamp.

Messages and assembled frames are capped at 8 MiB. Reject malformed input and unsupported JPEG or tile modes by handling `FormatException`. Call `reset()` at disconnect to discard pending fragments. Parser tests use synthetic messages. Live server interoperability still needs verification.
