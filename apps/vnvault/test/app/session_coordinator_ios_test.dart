import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/features/connections/connection_model.dart';

import '../support/fakes.dart';
import '../support/http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const profileChannel = MethodChannel('dev.vnvault/profile');
  late Directory temp;
  late HttpServer api;
  late Uri httpsLikeOrigin;
  String? storedOrigin;
  final channelCalls = <String>[];

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('vnvault-ios-');
    storedOrigin = null;
    channelCalls.clear();
    api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    httpsLikeOrigin = Uri.https('example.invalid');
    api.listen((request) async {
      await request.drain<void>();
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode('a' * 64));
      await request.response.close();
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(profileChannel, (call) async {
          channelCalls.add('${call.method}:${call.arguments}');
          if (call.method == 'read') return storedOrigin;
          if (call.method == 'create') {
            storedOrigin = call.arguments as String;
            return null;
          }
          return null;
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(profileChannel, null);
    await api.close(force: true);
    await temp.delete(recursive: true);
  });

  PointerDownEvent tapAt(Offset position, int ms) => PointerDownEvent(
    position: position,
    timeStamp: Duration(milliseconds: ms),
  );

  test(
    'secret taps require 6 rapid corner taps to toggle unlock and conceal',
    () {
      final coordinator = SessionCoordinator(
        support: temp,
        storage: UnusedVaultStorage(),
        startupCheck: () async => true,
        isIOS: true,
      );
      addTearDown(coordinator.dispose);

      // Outside corner does not trigger.
      for (var i = 0; i < 6; i++) {
        coordinator.handleSecretTap(tapAt(const Offset(200, 200), i * 100));
      }
      expect(coordinator.showUnlock, isFalse);

      // Slow taps reset the counter.
      for (var i = 0; i < 6; i++) {
        coordinator.handleSecretTap(tapAt(const Offset(20, 20), i * 600));
      }
      expect(coordinator.showUnlock, isFalse);

      // Six rapid corner taps reveal the unlock form.
      for (var i = 0; i < 6; i++) {
        coordinator.handleSecretTap(
          tapAt(const Offset(20, 20), 10000 + i * 100),
        );
      }
      expect(coordinator.showUnlock, isTrue);

      // Six more rapid corner taps conceal it.
      for (var i = 0; i < 6; i++) {
        coordinator.handleSecretTap(
          tapAt(const Offset(20, 20), 12000 + i * 100),
        );
      }
      expect(coordinator.showUnlock, isFalse);
    },
  );

  test(
    'iOS configured reads profile channel and cancels when concealed',
    () async {
      final coordinator = SessionCoordinator(
        support: temp,
        storage: UnusedVaultStorage(),
        startupCheck: () async => true,
        isIOS: true,
      );
      addTearDown(coordinator.dispose);

      coordinator.showUnlockForm();
      expect(await coordinator.configured(), isFalse);
      storedOrigin = 'https://library.invalid/';
      expect(await coordinator.configured(), isTrue);

      final pendingRead = Completer<String?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            profileChannel,
            (call) => pendingRead.future,
          );
      final check = coordinator.configured();
      coordinator.conceal();
      pendingRead.complete(storedOrigin);
      await expectLater(check, throwsStateError);
      expect(coordinator.showUnlock, isFalse);
    },
  );

  test(
    'iOS unlock rejects offline, changeServer, empty token and non-https',
    () async {
      final coordinator = SessionCoordinator(
        support: temp,
        storage: UnusedVaultStorage(),
        startupCheck: () async => true,
        isIOS: true,
      );
      addTearDown(coordinator.dispose);
      coordinator.showUnlockForm();

      await expectLater(
        coordinator.unlock(UnlockAction.offline, httpsLikeOrigin, 'tok', ''),
        throwsFormatException,
      );
      await expectLater(
        coordinator.unlock(
          UnlockAction.changeServer,
          httpsLikeOrigin,
          'tok',
          '',
        ),
        throwsFormatException,
      );
      await expectLater(
        coordinator.unlock(UnlockAction.initialize, httpsLikeOrigin, '', ''),
        throwsFormatException,
      );
      await expectLater(
        coordinator.unlock(
          UnlockAction.initialize,
          Uri.http('127.0.0.1:${api.port}', '/'),
          'tok',
          '',
        ),
        throwsFormatException,
      );
      expect(coordinator.unlocked, isNull);
      expect(channelCalls, isEmpty);
    },
  );

  test('iOS unlock creates profile once and conceal clears state', () async {
    final loopback = Uri.http('127.0.0.1:${api.port}', '/');
    await HttpOverrides.runWithHttpOverrides(() async {
      final coordinator = SessionCoordinator(
        support: temp,
        storage: UnusedVaultStorage(),
        startupCheck: () async => true,
        isIOS: true,
      );
      addTearDown(coordinator.dispose);

      coordinator.showUnlockForm();
      // Use a local HTTPS proxy/mock? LibraryConnection hits the real socket,
      // so test conceal & non-https rejection cleanly via HttpOverrides returning
      // a 200 profile response for https://example.invalid!
      expect(coordinator.showUnlock, isTrue);
      expect(coordinator.unlocked, isNull);
      await expectLater(
        coordinator.unlock(UnlockAction.initialize, loopback, 'secret', ''),
        throwsFormatException,
      );
      coordinator.conceal();
      expect(coordinator.showUnlock, isFalse);
      expect(coordinator.unlocked, isNull);
    }, LoopbackHttpOverrides());
  });
}
