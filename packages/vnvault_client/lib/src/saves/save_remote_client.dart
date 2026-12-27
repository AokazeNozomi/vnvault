import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../../validation.dart';
import 'save_archive.dart';

typedef SaveRequest = Future<String> Function(int id, String request);

/// Chunked RPC client for save snapshot history, upload and download.
final class SaveRemoteClient {
  const SaveRemoteClient(this._send, this.id);

  final SaveRequest _send;
  final int id;

  Future<Map<String, dynamic>> _request(Map<String, Object?> input) async {
    final result =
        jsonDecode(await _send(id, jsonEncode(input))) as Map<String, dynamic>;
    if (result.containsKey('error')) throw StateError('Save request rejected');
    return result;
  }

  Future<List<SaveSnapshot>> history() async {
    final value = await _request({'op': 'history'});
    final data = (value['history'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    return data.map(SaveSnapshot.fromMap).toList();
  }

  /// A second device can publish a new version while a confirmation dialog
  /// is open. Never promote the selected save on top of an unseen version.
  Future<List<SaveSnapshot>> checkedHistory(
    List<SaveSnapshot>? reviewed,
  ) async {
    final all = await history();
    if (reviewed != null &&
        reviewed.where((s) => s.current).firstOrNull?.id !=
            all.where((s) => s.current).firstOrNull?.id) {
      throw const SaveConflict();
    }
    return all;
  }

  Future<SaveSnapshot> upload(
    SaveArchive archive,
    String? parent, {
    required Future<void> Function() verifyState,
  }) async {
    await verifyState();
    final start = await _request({
      'op': 'begin',
      'bytes': archive.data.length,
      'digest': archive.digest,
      'files': archive.items.length,
      'parent': parent,
    });
    final revision = start['id'] as String;
    if (!isSha256Hex(revision)) {
      throw const FormatException('Invalid save revision');
    }
    for (var at = 0; at < archive.data.length; at += saveChunkSize) {
      final bytes = Uint8List.sublistView(
        archive.data,
        at,
        min(archive.data.length, at + saveChunkSize),
      );
      await _request({
        'op': 'write',
        'id': revision,
        'part': at ~/ saveChunkSize,
        'payload': base64Encode(bytes),
      });
    }
    await verifyState();
    final record = SaveSnapshot.fromMap(
      await _request({'op': 'commit', 'id': revision}),
    );
    if (record.digest != archive.digest || record.id != revision) {
      throw const FormatException('Save upload failed');
    }
    return record;
  }

  Future<SaveArchive> download(SaveSnapshot snapshot) async {
    final bytes = BytesBuilder(copy: false);
    for (var at = 0; at < snapshot.bytes; at += saveChunkSize) {
      final response = await _request({
        'op': 'read',
        'id': snapshot.id,
        'part': at ~/ saveChunkSize,
      });
      final chunk = base64Decode(response['payload'] as String);
      if (chunk.length != min(saveChunkSize, snapshot.bytes - at)) {
        throw const FormatException('Invalid save block');
      }
      bytes.add(chunk);
    }
    final data = bytes.takeBytes();
    if (sha256.convert(data).toString() != snapshot.digest) {
      throw const FormatException('Save integrity check failed');
    }
    return SaveArchive.unpack(data, snapshot.files);
  }
}
