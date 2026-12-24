import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selkies_dart/selkies_dart.dart';

import 'remote_input.dart';

class RemoteView extends StatefulWidget {
  const RemoteView({super.key});

  @override
  State<RemoteView> createState() => _RemoteViewState();
}

class _RemoteViewState extends State<RemoteView> {
  final _url = TextEditingController();
  final _username = TextEditingController();
  final _secret = TextEditingController();
  bool _token = false;
  bool _software = false;
  bool _audio = true;
  bool _busy = false;
  String _status = '';
  PacketPlayer? _player;
  SelkiesSession? _session;

  Future<void> _connect() async {
    if (_busy) return;
    final password = _secret.text;
    final user = _username.text;
    final uri = Uri.tryParse(_url.text.trim());
    if (uri == null || password.isEmpty || (!_token && user.isEmpty)) {
      setState(() => _status = 'Enter the endpoint and credentials.');
      return;
    }
    _secret.clear();
    setState(() {
      _busy = true;
      _status = 'Connecting…';
    });
    PacketPlayer? player;
    SelkiesSession? session;
    String result = 'Could not connect. Check the endpoint and credentials.';
    try {
      final decoder = await PacketPlayer.open(
        audio: _audio,
        software: _software,
      );
      player = decoder;
      if (!mounted) return;
      final stream = await SelkiesSession.connect(
        uri,
        username: _token ? '' : user,
        password: _token ? '' : password,
        token: _token ? password : '',
        audio: _audio,
        accept: (packet) => switch (packet) {
          H264Frame() => decoder.pushVideo(packet.bytes),
          OpusPacket() => decoder.pushAudio(packet.bytes),
        },
      );
      session = stream;
      if (!mounted) return;
      setState(() {
        _session = stream;
        _player = decoder;
        _status = 'Waiting for video…';
      });
      var ended = false;
      unawaited(
        stream.done.then((message) {
          ended = true;
          result = message;
        }),
      );
      while (mounted && !ended) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || ended) break;
        final count = await decoder.decodedFrames;
        if (!mounted) return;
        setState(() {
          _status =
              '${decoder.decoder} · ${stream.width}×${stream.height} · '
              '$count frames · ${stream.audioPackets} Opus · '
              '${stream.droppedPackets} dropped · ${stream.hasInput ? 'Control' : 'View only'}';
        });
      }
    } on FormatException {
      result = 'Check the WebSocket URL and sign-in method.';
    } on PlatformException {
      result = 'GStreamer failed. Check the decoder and audio plugins.';
    } on SocketException {
      result = 'Host unreachable.';
    } on HandshakeException {
      result = 'Secure connection failed. Check the server certificate.';
    } on TimeoutException {
      result = 'Connection timed out.';
    } on WebSocketException {
      result = 'WebSocket upgrade refused. Check the address and credentials.';
    } on HttpException {
      result = 'The server refused the connection.';
    } finally {
      session?.close();
      await player?.close();
      if (mounted) {
        setState(() {
          _busy = false;
          _status = result;
          _session = null;
          _player = null;
        });
      }
    }
  }

  @override
  void dispose() {
    _session?.close();
    _secret.dispose();
    _username.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) session?.close();
      },
      child: Scaffold(
        backgroundColor: const Color(0xff10151d),
        appBar: session == null
            ? AppBar(title: const Text('Connect to Selkies'))
            : null,
        body: SafeArea(
          child: session == null
              ? _form()
              : Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: session.width / session.height,
                          child: RemoteInput(
                            session: session,
                            child: PacketVideo(player: _player!),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _status,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          FilledButton(
                            onPressed: session.close,
                            child: const Text('Disconnect'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _form() => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: SizedBox(
        width: 480,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _url,
                  enabled: !_busy,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'WebSocket endpoint',
                    hintText: 'wss://host/api/websockets',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use session token'),
                  value: _token,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() {
                          _secret.clear();
                          _token = value;
                        }),
                ),
                if (!_token)
                  TextField(
                    controller: _username,
                    enabled: !_busy,
                    autocorrect: false,
                    decoration: const InputDecoration(labelText: 'Username'),
                  ),
                TextField(
                  controller: _secret,
                  enabled: !_busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  onSubmitted: (_) => _connect(),
                  decoration: InputDecoration(
                    labelText: _token ? 'Session token' : 'Password',
                  ),
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Audio'),
                  value: _audio,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _audio = value!),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use software decoding'),
                  value: _software,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _software = value!),
                ),
                if (_status.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(_status),
                  ),
                FilledButton(
                  onPressed: _busy ? null : _connect,
                  child: const Text('Connect'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
