import 'package:duwu_app/data/services/server_bind_policy.dart';
import 'package:duwu_app/data/services/widget_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  const server = ServerConfig(
    baseUrl: 'https://one.example',
    apiToken: 'test-key',
  );
  const image = '/uploads/camera.jpg';
  test(
    'thumbnails are distinct across server, account and replacement photos',
    () {
      final key = widgetImageKey('it', 'id', image, server);
      expect(key, matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(
        key,
        isNot(
          widgetImageKey(
            'it',
            'id',
            image,
            server.copyWith(baseUrl: 'https://two.example'),
          ),
        ),
      );
      expect(
        key,
        isNot(
          widgetImageKey(
            'it',
            'id',
            image,
            server.copyWith(apiToken: 'replacement'),
          ),
        ),
      );
      expect(
        key,
        isNot(widgetImageKey('it', 'id', '/uploads/new.jpg', server)),
      );
    },
  );

  test(
    'widget loads authenticated images only from an approved server, without redirects',
    () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        expect(request.followRedirects, isFalse);
        if (request.url.host == 'one.example') {
          expect(request.headers['Authorization'], 'Bearer test-key');
          return http.Response(
            '',
            302,
            headers: {'location': 'https://two.example/pic'},
          );
        }
        expect(request.headers['Authorization'], isNull);
        return http.Response.bytes([42], 200);
      });
      expect(await loadWidgetRemoteImage(client, image, server), isNull);
      for (final unsafe in [
        'http://third.example/pic',
        'https://user@third.example/pic',
        '/uploads/../photo',
      ]) {
        expect(await loadWidgetRemoteImage(client, unsafe, server), isNull);
      }
      expect(
        await loadWidgetRemoteImage(
          client,
          image,
          server.copyWith(baseUrl: 'http://192.168.10.8'),
        ),
        isNull,
      );
      expect(
        await loadWidgetRemoteImage(
          client,
          'https://third.example/pic',
          server,
        ),
        [42],
      );
      expect(requests, 2);
    },
  );
}
