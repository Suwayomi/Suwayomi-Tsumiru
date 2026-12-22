import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_notice.dart';
import 'package:tsumiru/src/features/account/data/signed_out.dart';
import 'package:tsumiru/src/features/auth/data/credential_snapshot.dart';
import 'package:tsumiru/src/features/auth/data/custom_headers_store.dart';
import 'package:tsumiru/src/features/auth/data/secure_credentials_provider.dart';
import 'package:tsumiru/src/features/local_server/data/local_server_controller.dart';
import 'package:tsumiru/src/features/local_server/data/local_server_downloader.dart';
import 'package:tsumiru/src/features/local_server/data/local_server_process_io.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/verified_download.dart';

import '../../src/features/tracking/data/oauth_test_storage.dart';

void main() {
  test('selects verified release assets and rejects mismatched digests', () async {
    final payload = utf8.encode('suwayomi-jar-bytes');
    final goodSha = sha256.convert(payload).toString();
    final checksums = '$goodSha  Suwayomi-Server-v2.4.2373.jar\n';
    final releaseJson = {
      'tag_name': 'v2.4.2373',
      'assets': [
        {
          'name': 'Suwayomi-Server-v2.4.2373-linux-x64.tar.gz',
          'browser_download_url': 'https://example.com/bundle.tar.gz',
          'size': 999,
        },
        {
          'name': 'Suwayomi-Server-v2.4.2373.jar',
          'browser_download_url': 'https://example.com/server.jar',
          'size': payload.length,
        },
      ],
    };

    final selected = selectSuwayomiReleaseAsset(releaseJson, checksums);
    expect(selected, isNotNull);
    expect(selected!.tag, 'v2.4.2373');
    expect(selected.sha256, goodSha);

    final previewRelease = {
      'tag_name': 'v2.4.2539',
      'assets': [
        {
          'name': 'Suwayomi-Server-v2.4.2539.jar',
          'browser_download_url': 'https://example.com/preview.jar',
          'size': payload.length,
          'digest': 'sha256:$goodSha',
        },
      ],
    };
    final previewSelected = selectSuwayomiReleaseAsset(previewRelease);
    expect(previewSelected, isNotNull);
    expect(previewSelected!.tag, 'v2.4.2539');
    expect(previewSelected.sha256, goodSha);

    final tempDir = await Directory.systemTemp.createTemp('tsumiru_dl_test');
    addTearDown(() => tempDir.delete(recursive: true));

    final goodClient = MockClient.streaming(
      (req, _) async => http.StreamedResponse(Stream.value(payload), 200),
    );
    final goodDest = File('${tempDir.path}/ok.jar');
    await VerifiedDownloadTask(client: goodClient).downloadToFile(
      url: selected.jarUrl,
      destination: goodDest,
      expectedSha256: goodSha,
      expectedSize: payload.length,
    );
    expect(await goodDest.readAsBytes(), payload);
    expect(await sha256FileHex(goodDest), goodSha);

    final badClient = MockClient.streaming(
      (req, _) async => http.StreamedResponse(Stream.value(payload), 200),
    );
    final badDest = File('${tempDir.path}/bad.jar');
    await expectLater(
      VerifiedDownloadTask(client: badClient).downloadToFile(
        url: selected.jarUrl,
        destination: badDest,
        expectedSha256: '0' * 64,
        expectedSize: payload.length,
      ),
      throwsA(isA<StateError>()),
    );
    expect(await badDest.exists(), isFalse);
  });

  test('preserves saved remote settings and suppresses custom headers when hosted', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: 'https://manga.example.com',
      DBKeys.serverExternalUrl.name: 'https://manga.example.com',
      DBKeys.serverLanUrl.name: 'http://192.168.1.50:4567',
      DBKeys.serverPortToggle.name: true,
      DBKeys.authType.name: AuthType.uiLogin.index,
      DBKeys.localServerEnabled.name: false,
    });
    final prefs = await SharedPreferences.getInstance();
    final secure = OAuthTestStorage();
    final remoteVault = credentialSnapshot(secure, prefs);
    await remoteVault.ensureLoaded(prefs);
    await remoteVault.update({kUiRefreshTokenSecureKey: 'remote-refresh'}, prefs);
    final controller = LocalServerController(prefs: prefs, secureStorage: secure);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        secureStorageProvider.overrideWithValue(secure),
        localServerControllerProvider.overrideWithValue(controller),
      ],
    );
    addTearDown(() {
      container.dispose();
      controller.dispose();
    });

    expect(container.read(serverUrlProvider), 'https://manga.example.com');
    expect(container.read(serverExternalUrlProvider), 'https://manga.example.com');
    expect(container.read(serverLanUrlProvider), 'http://192.168.1.50:4567');
    expect(container.read(serverPortToggleProvider), isTrue);
    expect(container.read(authTypeKeyProvider), AuthType.uiLogin);

    await controller.setEnabled(true, startNow: false);
    expect(container.read(serverUrlProvider), startsWith('http://127.0.0.1:'));
    expect(container.read(serverExternalUrlProvider), startsWith('http://127.0.0.1:'));
    expect(container.read(serverLanUrlProvider), isNull);
    expect(container.read(serverPortToggleProvider), isFalse);
    expect(container.read(authTypeKeyProvider), AuthType.none);
    expect(await container.read(customHttpHeadersProvider.future), isEmpty);

    container.read(authTypeKeyProvider.notifier).update(AuthType.basic);
    await container.read(signedOutProvider.notifier).set(true);
    await container
        .read(accountNoticeProvider.notifier)
        .set(AccountNoticeKind.passwordSignInRequired);
    final localVault = credentialSnapshot(secure, prefs, localServer: true);
    await localVault.ensureLoaded(prefs);
    await localVault.update({kUiRefreshTokenSecureKey: 'local-refresh'}, prefs);
    expect(container.read(authTypeKeyProvider), AuthType.basic);
    expect(prefs.getInt(DBKeys.authType.name), AuthType.uiLogin.index);
    expect(remoteVault[kUiRefreshTokenSecureKey], 'remote-refresh');

    await controller.setEnabled(false);
    expect(container.read(serverUrlProvider), 'https://manga.example.com');
    expect(container.read(serverExternalUrlProvider), 'https://manga.example.com');
    expect(container.read(serverLanUrlProvider), 'http://192.168.1.50:4567');
    expect(container.read(serverPortToggleProvider), isTrue);
    expect(container.read(authTypeKeyProvider), AuthType.uiLogin);
    expect(container.read(signedOutProvider), isFalse);
    expect(container.read(accountNoticeProvider), isNull);

    await controller.setEnabled(true, startNow: false);
    expect(container.read(authTypeKeyProvider), AuthType.basic);
    expect(container.read(signedOutProvider), isTrue);
    expect(
      container.read(accountNoticeProvider),
      AccountNoticeKind.passwordSignInRequired,
    );

    await controller.setCustomDataDir('/tmp/other-local-data', restartIfEnabled: false);
    expect(prefs.getInt(DBKeys.localServerAuthType.name), isNull);
    expect(prefs.getBool(kLocalSignedOutPrefKey), isNull);
    expect(prefs.getString(kLocalAccountNoticePrefKey), isNull);
    expect(localVault[kUiRefreshTokenSecureKey], isNull);
    expect(remoteVault[kUiRefreshTokenSecureKey], 'remote-refresh');
  });

  test('rejects invalid or busy custom ports and avoids busy loopback port', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final controller = LocalServerController(prefs: prefs);
    addTearDown(controller.dispose);

    expect(
      await controller.setCustomPort(80),
      LocalServerPortError.outOfRange,
    );
    expect(controller.customPort, isNull);

    final occupied = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(occupied.close);
    expect(
      await controller.setCustomPort(occupied.port),
      LocalServerPortError.unavailable,
    );
    expect(controller.customPort, isNull);

    final chosen = await pickLoopbackPort(preferred: occupied.port);
    expect(chosen, isNot(occupied.port));
    expect(chosen, greaterThan(0));

    final basicProbe = await probeAboutServer(
      4567,
      client: MockClient.streaming(
        (_, _) async => http.StreamedResponse(
          const Stream.empty(),
          404,
          headers: const {'www-authenticate': 'Basic realm="Suwayomi"'},
        ),
      ),
    );
    expect(basicProbe?.name, 'Suwayomi-Server');

    final uiProbe = await probeAboutServer(
      4567,
      client: MockClient.streaming((req, body) async {
        if (req.method == 'GET') {
          return http.StreamedResponse(const Stream.empty(), 404);
        }
        final q = (json.decode(await body.bytesToString()) as Map)['query']
            as String;
        final res = q.contains('aboutServer')
            ? '{"data":{"aboutServer":{"name":"Suwayomi-Server","version":"v2.4.2539"}}}'
            : '{"data":null,"errors":[{"message":"Unauthorized"}]}';
        return http.StreamedResponse(Stream.value(utf8.encode(res)), 200);
      }),
    );
    expect(uiProbe?.version, 'v2.4.2539');
  });
}
