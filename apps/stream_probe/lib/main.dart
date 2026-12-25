import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gstreamer_flutter/gstreamer_flutter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selkies_dart/selkies_dart.dart';

import 'remote_view.dart';

void main([List<String> arguments = const []]) => runApp(
  MaterialApp(
    debugShowCheckedModeBanner: false,
    home: StreamProbe(
      checkSoftware: arguments.contains('--check-software'),
      frameRate: arguments.contains('--60-fps')
          ? SelkiesFrameRate.fps60
          : SelkiesFrameRate.fps30,
    ),
  ),
);

/// Replays a synthetic key frame as Selkies 2.3.1 binary messages.
Future<int> probe(PacketPlayer player) async {
  final bars = await rootBundle.load('assets/bars.h264');
  final packet = Uint8List(12 + bars.lengthInBytes)
    ..setAll(0, [4, 0x11, 0, 1, 0, 0, 5, 0, 3, 32, 0, 1])
    ..setAll(12, Uint8List.sublistView(bars));
  final frame = SelkiesMediaParser().add(packet)! as H264Frame;
  for (var i = 0; i < 80; i++) {
    player.pushVideo(frame.bytes);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final count = await player.decodedFrames;
    if (count >= 3) return count;
  }
  throw TimeoutException('No sustained video output from ${player.decoder}');
}

class StreamProbe extends StatefulWidget {
  const StreamProbe({
    super.key,
    this.checkSoftware = false,
    this.frameRate = SelkiesFrameRate.fps30,
  });
  final bool checkSoftware;
  final SelkiesFrameRate frameRate;
  @override
  State<StreamProbe> createState() => _StreamProbeState();
}

class _StreamProbeState extends State<StreamProbe> {
  PacketPlayer? _player;
  bool _busy = false;
  String _status = 'Select a decoder to start.';

  @override
  void initState() {
    super.initState();
    if (widget.checkSoftware) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_run(true));
      });
    }
  }

  Future<void> _remote() async {
    final previous = _player;
    setState(() {
      _busy = true;
      _player = null;
      _status = 'Select a decoder to start.';
    });
    try {
      await previous?.close();
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => RemoteView(frameRate: widget.frameRate),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run(bool software) async {
    final previous = _player;
    setState(() {
      _player = null;
      _busy = true;
      _status = 'Decoding…';
    });
    try {
      await previous?.close();
      if (!mounted) return;
      final player = await PacketPlayer.open(audio: false, software: software);
      if (!mounted) {
        await player.close();
        return;
      }
      setState(() => _player = player);
      if (widget.checkSoftware) {
        // A remote peer can take a while to send the first keyframe. Exercise
        // the empty native texture before submitting any data in package CI.
        await WidgetsBinding.instance.endOfFrame;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
      final count = await probe(player);
      _status = '${player.decoder} · $count frames decoded';
      if (widget.checkSoftware) stdout.writeln(_status);
    } on Object catch (e) {
      _status = e.toString();
      if (widget.checkSoftware) stderr.writeln(_status);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    unawaited(_player?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xff10151d),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: AspectRatio(
                  aspectRatio: 1.6,
                  child: ColoredBox(
                    color: Colors.black,
                    child: _player == null
                        ? const SizedBox.expand()
                        : PacketVideo(player: _player!),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(_status, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _busy ? null : _remote,
                  child: const Text('Connect to Selkies'),
                ),
                FilledButton(
                  autofocus: true,
                  onPressed: _busy ? null : () => _run(false),
                  child: const Text('Test hardware'),
                ),
                FilledButton(
                  onPressed: _busy ? null : () => _run(true),
                  child: const Text('Test software'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
