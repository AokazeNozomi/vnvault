import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:gstreamer_flutter/selkies_player.dart';

import 'measurements.dart';

class RemoteView extends StatefulWidget {
  const RemoteView({super.key, required this.frameRate});

  final SelkiesFrameRate frameRate;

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
  bool _webRtc = false;
  bool get _busy => _player != null;
  String _status = '';
  SelkiesPlayer? _player;
  ProbeRecording? _recording;

  void _connect() {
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
      _status = 'Connecting…';
      _recording = ProbeRecording.fromEnvironment(
        audio: _audio,
        frameRate: widget.frameRate,
      );
      _player = SelkiesPlayer(
        key: UniqueKey(),
        endpoint: uri,
        username: _token ? '' : user,
        password: _token ? '' : password,
        token: _token ? password : '',
        audio: _audio,
        webRtc: _webRtc,
        frameRate: widget.frameRate,
        software: _software,
        onSample: _recording?.add,
        onStatus: (message) => setState(() => _status = message),
        onDisconnected: _disconnect,
      );
    });
  }

  void _disconnect([String reason = 'Disconnected']) {
    if (!mounted || !_busy) return;
    final recording = _recording;
    setState(() {
      _player = null;
      _status = reason;
    });
    if (recording != null) unawaited(_save(recording));
  }

  Future<void> _save(ProbeRecording recording) async {
    String result;
    try {
      final file = await recording.finish();
      if (file == null) return;
      result = 'Saved ${file.uri.pathSegments.last}.';
    } on FileSystemException {
      result = 'Could not save measurements. Check VNVAULT_PROBE_DIRECTORY.';
    }
    if (mounted && recording == _recording) {
      setState(() => _status = '$_status $result');
    }
  }

  @override
  void dispose() {
    _secret.dispose();
    _username.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _disconnect();
      },
      child: Scaffold(
        backgroundColor: const Color(0xff10151d),
        appBar: !_busy
            ? AppBar(
                title: const Text('Connect to Selkies'),
                actions: [
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: Text('${widget.frameRate.fps} fps requested'),
                  ),
                ],
              )
            : null,
        body: SafeArea(
          child: !_busy
              ? _form()
              : Column(
                  children: [
                    Expanded(child: _player!),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _status,
                              key: const ValueKey('playback-status'),
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          FilledButton(
                            onPressed: _disconnect,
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
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('WebRTC'),
                  subtitle: const Text('Requires a host in WebRTC mode.'),
                  value: _webRtc,
                  onChanged: (v) => setState(() => _webRtc = v),
                ),
                if (!_webRtc)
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
                    child: Text(
                      _status,
                      key: const ValueKey('playback-status'),
                    ),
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
