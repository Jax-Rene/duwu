import 'dart:async';
import 'dart:io';

import 'package:duwu_app/data/services/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  group('validateServerUrl transport policy', () {
    test('accepts HTTPS URLs and normalizes trailing slashes & default port', () {
      final v1 = validateServerUrl('https://duwu.jaxrene.dev///');
      expect(v1.isAllowed, isTrue);
      expect(v1.status, ServerUrlStatus.validHttps);
      expect(v1.normalizedBaseUrl, 'https://duwu.jaxrene.dev');
      expect(v1.canonicalKey, 'https://duwu.jaxrene.dev:443');

      final v2 = validateServerUrl('HTTPS://DUWU.JAXRENE.DEV:443/');
      expect(v2.isAllowed, isTrue);
      expect(v2.canonicalKey, v1.canonicalKey);

      final v3 = validateServerUrl('https://example.com:8443/duwu/');
      expect(v3.isAllowed, isTrue);
      expect(v3.normalizedBaseUrl, 'https://example.com:8443/duwu');
      expect(v3.canonicalKey, 'https://example.com:8443/duwu');
    });

    test('accepts loopback HTTP URLs by default', () {
      for (final url in [
        'http://localhost:8080',
        'http://127.0.0.1:8080',
        'http://127.0.0.2:9000/',
        'http://[::1]:8080',
      ]) {
        final v = validateServerUrl(url);
        expect(v.isAllowed, isTrue, reason: 'Expected loopback allowed: $url');
        expect(v.status, ServerUrlStatus.validLoopbackHttp);
      }
    });

    test('requires explicit acknowledgement for local LAN HTTP', () {
      for (final url in [
        'http://192.168.1.20:8080',
        'http://10.0.0.5:8080',
        'http://172.16.0.1:8080',
        'http://172.31.255.254:8080',
        'http://169.254.10.2:8080',
        'http://[fd00::1]:8080',
        'http://[fe80::1]:8080',
        'http://nas.local:8080',
        'http://duwu.lan:8080',
        'http://server.home.arpa:8080',
      ]) {
        final blocked = validateServerUrl(url);
        expect(blocked.isAllowed, isFalse, reason: 'Should require confirm: $url');
        expect(blocked.status, ServerUrlStatus.requiresLanHttpConfirmation);

        final allowed = validateServerUrl(url, allowInsecureLanHttp: true);
        expect(allowed.isAllowed, isTrue, reason: 'Should allow when confirmed: $url');
        expect(allowed.status, ServerUrlStatus.validLanHttp);
      }
    });

    test('always rejects public HTTP even when LAN HTTP is allowed', () {
      for (final url in [
        'http://duwu.example.com',
        'http://8.8.8.8:8080',
        'http://172.15.0.1:8080',
        'http://172.32.0.1:8080',
        'http://[::ffff:8.8.8.8]:8080',
      ]) {
        final vDefault = validateServerUrl(url);
        expect(vDefault.isAllowed, isFalse);
        expect(vDefault.status, ServerUrlStatus.publicHttpRejected);

        final vLanFlag = validateServerUrl(url, allowInsecureLanHttp: true);
        expect(vLanFlag.isAllowed, isFalse);
        expect(vLanFlag.status, ServerUrlStatus.publicHttpRejected);
      }
    });

    test('rejects invalid schemes, embedded userinfo, query/fragment, and unspecified IPs', () {
      for (final url in [
        '',
        '   ',
        'ftp://example.com',
        'https://user:pass@example.com',
        'https://example.com?token=123',
        'https://example.com#secret',
        'http://0.0.0.0:8080',
        'http://[::]:8080',
        'not-a-url',
      ]) {
        final v = validateServerUrl(url, allowInsecureLanHttp: true);
        expect(v.isAllowed, isFalse, reason: 'Should reject: $url');
        expect(v.status, ServerUrlStatus.invalidUrl);
      }
    });

    test('isSameServerUrl compares canonical scheme, host, port, and subpath', () {
      expect(
        isSameServerUrl('https://duwu.example.com', 'https://DUWU.EXAMPLE.COM:443/'),
        isTrue,
      );
      expect(
        isSameServerUrl('https://a.example.com', 'https://b.example.com'),
        isFalse,
      );
      expect(
        isSameServerUrl('https://a.example.com:8443', 'https://a.example.com:9443'),
        isFalse,
      );
      expect(
        isSameServerUrl('https://a.example.com/u1', 'https://a.example.com/u2'),
        isFalse,
      );
    });
  });

  group('parsePastedServerConfig credential isolation', () {
    const boundA = ServerConfig(
      baseUrl: 'https://server-a.example.com',
      apiToken: 'secret-token-a',
    );

    test('clears old token when pasting a different server URL without #token', () {
      final res = parsePastedServerConfig(
        'https://server-b.example.com',
        currentUrl: boundA.baseUrl,
        currentToken: boundA.apiToken,
        boundConfig: boundA,
      );
      expect(res.isError, isFalse);
      expect(res.url, 'https://server-b.example.com');
      expect(res.token, isEmpty);
      expect(res.clearedOldToken, isTrue);
    });

    test('clears old token when pasting a different server URL with empty # fragment', () {
      final res = parsePastedServerConfig(
        'https://server-b.example.com#   ',
        currentUrl: boundA.baseUrl,
        currentToken: boundA.apiToken,
        boundConfig: boundA,
      );
      expect(res.isError, isFalse);
      expect(res.url, 'https://server-b.example.com');
      expect(res.token, isEmpty);
      expect(res.clearedOldToken, isTrue);
    });

    test('extracts both URL and token when clipboard contains URL#TOKEN', () {
      final res = parsePastedServerConfig(
        'https://server-b.example.com#token-b#with-hash',
        currentUrl: boundA.baseUrl,
        currentToken: boundA.apiToken,
        boundConfig: boundA,
      );
      expect(res.isError, isFalse);
      expect(res.url, 'https://server-b.example.com');
      expect(res.token, 'token-b#with-hash');
      expect(res.clearedOldToken, isFalse);
    });

    test('keeps current URL when pasting plain token for same-server renewal', () {
      final res = parsePastedServerConfig(
        'renewed-token-a',
        currentUrl: boundA.baseUrl,
        currentToken: boundA.apiToken,
        boundConfig: boundA,
      );
      expect(res.isError, isFalse);
      expect(res.url, boundA.baseUrl);
      expect(res.token, 'renewed-token-a');
      expect(res.clearedOldToken, isFalse);
    });

    test('keeps existing token when pasting same-origin URL', () {
      final res = parsePastedServerConfig(
        'https://server-a.example.com/',
        currentUrl: boundA.baseUrl,
        currentToken: boundA.apiToken,
        boundConfig: boundA,
      );
      expect(res.isError, isFalse);
      expect(res.token, boundA.apiToken);
      expect(res.clearedOldToken, isFalse);
    });

    test('returns error without mutating fields when clipboard is empty', () {
      final res = parsePastedServerConfig(
        '   ',
        currentUrl: boundA.baseUrl,
        currentToken: boundA.apiToken,
        boundConfig: boundA,
      );
      expect(res.isError, isTrue);
      expect(res.url, boundA.baseUrl);
      expect(res.token, boundA.apiToken);
    });
  });

  group('formatUserFriendlyError', () {
    test('maps technical exceptions to clean Chinese messages without raw leakage', () {
      final authMsg = formatUserFriendlyError(
        const ApiHttpException(401, 'Server error 401', responseBody: '{"err":"bad"}'),
      );
      expect(authMsg, contains('鉴权失败'));
      expect(authMsg, isNot(contains('HttpException')));
      expect(authMsg, isNot(contains('{"err"')));

      final serverErr = formatUserFriendlyError(
        const ApiHttpException(500, 'Server error 500', responseBody: 'stacktrace'),
      );
      expect(serverErr, contains('服务器内部异常'));
      expect(serverErr, isNot(contains('stacktrace')));

      final timeoutMsg = formatUserFriendlyError(TimeoutException('timed out'));
      expect(timeoutMsg, contains('超时'));
      expect(timeoutMsg, isNot(contains('TimeoutException')));

      final socketMsg = formatUserFriendlyError(
        const SocketException('Failed host lookup: internal.host'),
      );
      expect(socketMsg, contains('无法连接到服务器'));
      expect(socketMsg, isNot(contains('SocketException')));
      expect(socketMsg, isNot(contains('internal.host')));

      final clientMsg = formatUserFriendlyError(
        http.ClientException('Connection reset by peer'),
      );
      expect(clientMsg, contains('网络请求失败'));
      expect(clientMsg, isNot(contains('ClientException')));

      final fallbackMsg = formatUserFriendlyError(
        StateError('internal secret state'),
        fallback: '同步失败，请稍后重试',
      );
      expect(fallbackMsg, '同步失败，请稍后重试');
      expect(fallbackMsg, isNot(contains('internal secret')));
    });
  });
}
