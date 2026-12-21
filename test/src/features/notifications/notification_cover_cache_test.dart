// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tsumiru/src/features/notifications/data/background/notification_background_client.dart';
import 'package:tsumiru/src/features/offline/data/background/background_token_record.dart';

class _Cache extends Fake implements CacheManager {
  final cachedKeys = <String>{};
  final downloads =
      <({String url, String key, Map<String, String>? headers})>[];

  FileInfo _info(String key, FileSource source) {
    final file = MemoryFileSystem().file('cover')..writeAsBytesSync([7]);
    return FileInfo(file, source, DateTime(2100), key);
  }

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async => cachedKeys.contains(key) ? _info(key, FileSource.Cache) : null;

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    downloads.add((url: url, key: key ?? url, headers: authHeaders));
    cachedKeys.add(key ?? url);
    return _info(url, FileSource.Online);
  }
}

BackgroundTokenRecord _record(String authType) => BackgroundTokenRecord(
  gen: 0,
  authType: authType,
  endpoint: 'https://server|-',
  identityEpoch: 0,
  catalogServerId: 'catalog',
  accessToken: 'token',
  basicCredential: 'Basic abc',
);

void main() {
  const app = NotificationEndpoint(baseUrl: 'https://server', addPort: false);
  const lan = NotificationEndpoint(baseUrl: 'http://lan', addPort: false);

  NotificationBackgroundClient client(String authType, _Cache cache) =>
      NotificationBackgroundClient(
        endpoint: lan,
        cacheEndpoint: app,
        record: _record(authType),
        broker: TokenBroker(
          read: () async => _record(authType),
          write: (_) async {},
          refreshFn: (_) async => (tokens: null, transient: false),
        ),
        httpClient: MockClient((_) async {
          return http.Response('', 200);
        }),
        coverCache: cache,
      );


  test(
    'external custom covers go without credentials under their URL',
    () async {
      final cache = _Cache();
      const external = 'https://elsewhere/cover.jpg';
      await client('basic', cache).fetchCover(external);
      expect(cache.downloads.single.key, external);
      expect(cache.downloads.single.headers, isEmpty);
    },
  );
}
