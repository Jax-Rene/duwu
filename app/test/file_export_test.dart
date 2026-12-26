import 'package:duwu_app/data/services/file_export.dart';
import 'package:duwu_app/data/services/share_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.duwu.app/share');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bytes = Uint8List.fromList([137, 80, 78, 71]);
  Future<String> save() =>
      NativeShareService().saveImageToGallery(bytes, 'preview.png');

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('cancellation is not a gallery success or a write failure', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'SAVE_CANCELLED'),
    );
    await expectLater(save(), throwsA(isA<ExportCancelled>()));
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'SAVE_FAILED'),
    );
    await expectLater(save(), throwsA(isA<PlatformException>()));
  });

  test('missing save result never implies a gallery location', () async {
    for (final bad in [null, '', '  ']) {
      messenger.setMockMethodCallHandler(channel, (call) async => bad);
      await expectLater(save(), throwsFormatException);
    }
  });

  test('a confirmed native destination is returned verbatim', () async {
    for (final destination in ['所选位置', '相册/Duwu/preview.png']) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'saveImageToGallery');
        expect(call.arguments['fileName'], 'preview.png');
        expect(call.arguments['bytes'], bytes);
        return destination;
      });
      expect(await save(), destination);
    }
  });
}
