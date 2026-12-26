import 'package:duwu_app/data/services/native_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _sendNativeShareEvent(Object? arguments) {
  return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        'com.duwu.app/native',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall('onShareReceived', arguments),
        ),
        (_) {},
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IncomingSharePayload & error sanitization', () {
    test(
      'parses image, image_error, text, and deep-link payloads without schema drift',
      () {
        final image = IncomingSharePayload.fromMap(const {
          'type': 'image',
          'path': '/cache/incoming_shares/shared_1.jpg',
        });
        expect(image.type, 'image');
        expect(image.path, '/cache/incoming_shares/shared_1.jpg');
        expect(image.text, isEmpty);

        final imageErr = IncomingSharePayload.fromMap(const {
          'type': 'image_error',
          'text': '图片超过 50MB 上限，请先裁剪或压缩后再分享',
        });
        expect(imageErr.type, 'image_error');
        expect(imageErr.text, '图片超过 50MB 上限，请先裁剪或压缩后再分享');
        expect(imageErr.path, isEmpty);

        final text = IncomingSharePayload.fromMap(const {
          'type': 'text',
          'text': 'https://item.jd.com/123.html',
        });
        expect(text.type, 'text');
        expect(text.text, 'https://item.jd.com/123.html');

        final deepLink = IncomingSharePayload.fromMap(const {
          'type': 'item',
          'text': 'it_42',
        });
        expect(deepLink.type, 'item');
        expect(deepLink.text, 'it_42');

        final empty = IncomingSharePayload.fromMap(const {});
        expect(empty.type, isEmpty);
        expect(empty.text, isEmpty);
        expect(empty.path, isEmpty);
      },
    );

    test(
      'preserves actionable Chinese errors and strips raw exceptions, URIs, and paths',
      () {
        expect(
          sanitizeShareErrorMessage('图片超过 50MB 上限，请先裁剪或压缩后再分享'),
          '图片超过 50MB 上限，请先裁剪或压缩后再分享',
        );
        expect(
          sanitizeShareErrorMessage('  暂不支持该图片格式，请另存为 JPEG、PNG 或 WebP 后重新分享  '),
          '暂不支持该图片格式，请另存为 JPEG、PNG 或 WebP 后重新分享',
        );

        const unsafeMessages = <String>[
          '',
          '   ',
          'java.lang.SecurityException: Permission Denial',
          'android.graphics.ImageDecoder\$DecodeException: failed',
          'Error: unable to open content://media/external/images/42',
          'failed reading file:///data/user/0/com.duwu.duwu_app/cache/a.jpg',
          '读取失败 /storage/emulated/0/DCIM/secret.jpg',
          '第一行\n第二行堆栈',
        ];
        for (final msg in unsafeMessages) {
          expect(
            sanitizeShareErrorMessage(msg),
            kDefaultShareImageErrorMessage,
            reason: 'Expected unsafe message to be replaced: $msg',
          );
        }
      },
    );
  });

  group('IncomingShareGate delivery ordering', () {
    test('consumes cold-start initial share at most once', () {
      final gate = IncomingShareGate();
      expect(gate.tryConsumeInitialShare(), isTrue);
      expect(gate.tryConsumeInitialShare(), isFalse);
    });

    test(
      'blocks stale initial share once a newer live deep link or share arrives',
      () {
        final gate = IncomingShareGate();
        gate.markLiveShare();
        expect(gate.tryConsumeInitialShare(), isFalse);
      },
    );
  });

  group('NativeBridgeService onShareReceived channel', () {
    test(
      'emits image, image_error, text, and deep-link payloads without duplicates and ignores invalid payloads',
      () async {
        NativeBridgeService.instance.init();
        // Calling init() again must stay idempotent and not duplicate callbacks.
        NativeBridgeService.instance.init();

        final received = <IncomingSharePayload>[];
        final sub = NativeBridgeService.instance.onShareReceived.listen(
          received.add,
        );
        addTearDown(sub.cancel);

        await _sendNativeShareEvent(const {
          'type': 'image',
          'path': '/cache/incoming_shares/shared_norm.jpg',
        });
        await _sendNativeShareEvent(const {
          'type': 'image_error',
          'text': '图片超过 50MB 上限，请先裁剪或压缩后再分享',
        });
        await _sendNativeShareEvent(const {'type': 'text', 'text': '分享商品文案'});
        await _sendNativeShareEvent(const {'type': 'wish'});
        // Invalid / empty-type events must be ignored safely.
        await _sendNativeShareEvent(const {'type': '', 'text': 'ignored'});
        await _sendNativeShareEvent('not-a-map');
        await Future<void>.delayed(Duration.zero);

        expect(received.length, 4);
        expect(received[0].type, 'image');
        expect(received[0].path, '/cache/incoming_shares/shared_norm.jpg');
        expect(received[1].type, 'image_error');
        expect(received[1].text, '图片超过 50MB 上限，请先裁剪或压缩后再分享');
        expect(received[2].type, 'text');
        expect(received[2].text, '分享商品文案');
        expect(received[3].type, 'wish');
      },
    );
  });
}
