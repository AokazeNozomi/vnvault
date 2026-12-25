import 'dart:typed_data';

import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

void main() {
  late SelkiesMediaParser parser;
  setUp(() => parser = SelkiesMediaParser());
  MediaPacket? send(List<int> data) => parser.add(Uint8List.fromList(data));

  test('fragments allow complete audio between video pieces', () {
    expect(send([9, 2, 4, 17, 255, 254, 0]), isNull);
    final audio = send([1, 0, 10, 20])! as OpusPacket;
    expect(audio.bytes, [10, 20]);
    expect(audio.sampleTimestamp, isNull);
    final video = send([9, 1, 0, 5, 0, 3, 32, 0, 0, 1, 2])! as H264Frame;
    expect(video.keyFrame, isTrue);
    expect(video.id, 65534);
    expect((video.width, video.height), (1280, 800));
    expect(video.bytes, [1, 2]);
  });

  test('RED copies are never played twice', () {
    final audio =
        send([1, 129, 0, 0, 1, 224, 239, 0, 0, 2, 111, 20, 21, 22])!
            as OpusPacket;
    expect(audio.sampleTimestamp, 480);
    expect(audio.quiet, isTrue);
    expect(audio.bytes, [22]);
  });

  test('a quiet marker preserves partial video and the Opus tail', () {
    expect(send([9, 2, 4, 17, 0, 1, 0]), isNull);
    expect(send([1, 0x80]), isNull);
    final tail = send([1, 0x80, 0xfc, 0xff, 0xfe])! as OpusPacket;
    expect(tail.quiet, isTrue);
    expect(tail.bytes, [0xfc, 0xff, 0xfe]);
    final video = send([9, 1, 0, 5, 0, 3, 32, 0, 0, 1, 2])! as H264Frame;
    expect(video.bytes, [1, 2]);
  });

  test('rejects incomplete, unsupported and malformed messages', () {
    for (final bad in <List<int>>[
      [],
      [1],
      [1, 0],
      [1, 1],
      [1, 0x81],
      [1, 1, 2],
      [4, 17],
      [9, 1, 2],
      [9, 3, 9],
      [8],
      [1, 1, 0, 0, 0, 0, 255, 0, 0, 9, 1, 2],
    ]) {
      expect(() => send(bad), throwsFormatException);
    }
    expect(send([7, 42]), isNull);
  });

  test('connection reset discards private fragments', () {
    send([9, 2, 1, 0]);
    parser.reset();
    expect(() => send([9, 1, 50]), throwsFormatException);
  });
}
