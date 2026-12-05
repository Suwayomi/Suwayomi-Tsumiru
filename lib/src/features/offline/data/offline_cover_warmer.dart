// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/crash/diagnostics.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/network/server_image_cache_url.dart';
import '../../../widgets/cover_cache/cover_cache.dart';
import '../../../widgets/server_image.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../auth/data/custom_headers_store.dart';
import '../../manga_book/domain/manga/manga_model.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../../settings/presentation/server/widget/credential_popup/credentials_popup.dart';

part 'offline_cover_warmer.g.dart';

// Keep alive: background warming outlives the auto-disposed library providers that trigger it.
@Riverpod(keepAlive: true)
class OfflineCoverWarmer extends _$OfflineCoverWarmer {
  static const _concurrency = 4;

  final _inFlight = <String>{};

  // Keys found in, or written to, the cover cache by this process: library
  // reloads skip a cache lookup per series.
  final _cached = <String>{};

  // Fingerprint of the last library whose covers were all checked, with when,
  // and the covers that could not be fetched then. A cold start with the same
  // library only retries those while the check is recent; a weekly full pass
  // still catches covers the cache dropped.
  static const _signatureKey = 'offline_cover_warm_signature';
  static const _retryKey = 'offline_cover_warm_retry';
  static const _signatureMaxAge = Duration(days: 7);

  @override
  void build() {}

  /// After the cover cache is emptied: the next warm checks every cover.
  void forgetWarmedCovers() {
    _cached.clear();
    final prefs = ref.read(sharedPreferencesProvider);
    unawaited(prefs.remove(_signatureKey));
    unawaited(prefs.remove(_retryKey));
  }

  static String _signature(Iterable<String> keys) =>
      sha1.convert(utf8.encode((keys.toList()..sort()).join('\n'))).toString();

  bool _recentlyWarmed(String signature) {
    final stored = ref.read(sharedPreferencesProvider).getString(_signatureKey);
    final separator = stored?.lastIndexOf(':') ?? -1;
    if (stored == null || separator < 0) return false;
    if (stored.substring(0, separator) != signature) return false;
    final at = int.tryParse(stored.substring(separator + 1));
    if (at == null) return false;
    final age = DateTime.now().difference(
      DateTime.fromMillisecondsSinceEpoch(at),
    );
    return !age.isNegative && age < _signatureMaxAge;
  }

  Future<void> warmLibraryCovers(List<MangaDto> mangas) async {
    if (kIsWeb) return;
    final auth = ref.read(authCredentialsStoreProvider.notifier);
    final epoch = auth.sessionEpoch;
    bool current() =>
        ref.mounted && !auth.sessionChanging && auth.sessionEpoch == epoch;
    if (!current()) return;
    final baseUrl = ref.read(serverUrlProvider);
    final stableBaseUrl = ref.read(serverExternalUrlProvider);
    final port = ref.read(serverPortProvider);
    final addPort = ref.read(serverPortToggleProvider).ifNull();
    final manager = ref.read(coverCacheManagerProvider);

    final authType = ref.read(authTypeKeyProvider);
    final credentials = ref.read(authCredentialsStoreProvider).value;
    final watch = Stopwatch()..start();
    final keys = <String>{};
    final pending = <({String url, String cacheKey, bool external})>[];
    for (final manga in mangas) {
      final thumb = manga.displayCoverUrl;
      if (thumb.isBlank) continue;
      final url = serverFileUrl(
        path: thumb,
        baseUrl: baseUrl,
        port: port,
        addPort: addPort,
        appendApiToUrl: false,
      );
      if (url.isEmpty) continue;
      // External covers cache under their own URL, like their widgets do.
      final external = isExternalImageUrl(
        imageUrl: thumb,
        baseUrl: baseUrl,
        port: port,
        addPort: addPort,
      );
      final serverCacheKey = accountImageCacheKey(
        serverImageCacheUrl(
          path: thumb,
          activeBaseUrl: baseUrl,
          stableBaseUrl: stableBaseUrl,
          port: port,
          addPort: addPort,
          appendApiToUrl: false,
        ),
        authType: authType,
        store: auth,
        credentials: credentials,
        coverVersion: manga.coverVersion,
      );
      final cacheKey = external ? url : serverCacheKey;
      keys.add(cacheKey);
      if (_inFlight.contains(cacheKey) || _cached.contains(cacheKey)) continue;
      pending.add((url: url, cacheKey: cacheKey, external: external));
    }
    final prefs = ref.read(sharedPreferencesProvider);
    final signature = _signature(keys);
    final recent = pending.isNotEmpty && _recentlyWarmed(signature);
    if (recent) {
      final retry = (prefs.getStringList(_retryKey) ?? const []).toSet();
      _cached.addAll(keys.difference(retry));
      pending.removeWhere((request) => !retry.contains(request.cacheKey));
    }
    final checked = pending.length;
    var fetched = 0;
    final failed = <String>{};

    Future<void> warmOne(
      ({String url, String cacheKey, bool external}) request,
    ) async {
      final cacheKey = request.cacheKey;
      if (!current() || !_inFlight.add(cacheKey)) return;
      try {
        final cached = await manager.getFileFromCache(cacheKey);
        if (cached != null) _cached.add(cacheKey);
        if (!current() || cached != null) return;
        // External covers carry no server credentials; the null auth type
        // below keeps every header branch empty and the token unset.
        final authType = request.external
            ? null
            : ref.read(authTypeKeyProvider);
        final basicToken = request.external
            ? null
            : ref.read(credentialsProvider).value;
        final creds = request.external
            ? null
            : ref.read(authCredentialsStoreProvider).value;
        Map<String, String>? headers;
        if (authType == AuthType.basic && basicToken != null) {
          headers = {"Authorization": basicToken};
        } else if (authType == AuthType.simpleLogin) {
          headers = creds?.simpleLoginCookieHeader;
        }
        final serverCustomHeaders =
            ref.read(customHttpHeadersProvider).value ?? const {};
        final customHeaders = request.external
            ? const <String, String>{}
            : serverCustomHeaders;
        if (customHeaders.isNotEmpty) {
          headers = applyCustomHeaders(
            Map<String, String>.from(headers ?? const {}),
            customHeaders,
          );
        }
        final uiToken = authType == AuthType.uiLogin
            ? creds?.uiAccessToken
            : null;
        headers = withUiLoginImageAuth(headers, uiToken);
        final fetchUrl = uiLoginImageUrl(request.url, uiToken);
        await manager.downloadFile(
          fetchUrl,
          key: cacheKey,
          authHeaders: headers,
        );
        _cached.add(cacheKey);
        fetched++;
      } catch (_) {
        failed.add(cacheKey);
      } finally {
        _inFlight.remove(cacheKey);
      }
    }

    for (var i = 0; i < pending.length; i += _concurrency) {
      if (!current()) return;
      final batch = pending.skip(i).take(_concurrency);
      await Future.wait(batch.map(warmOne));
    }
    if (!current()) return;
    // Only a run that got to every cover may let the next one skip them. A
    // retry-only run keeps the date of the full check it relies on.
    if (checked > 0 &&
        keys.every((key) => _cached.contains(key) || failed.contains(key))) {
      if (!recent) {
        unawaited(
          prefs.setString(
            _signatureKey,
            '$signature:${DateTime.now().millisecondsSinceEpoch}',
          ),
        );
      }
      unawaited(prefs.setStringList(_retryKey, failed.toList()..sort()));
    }
    recordDetail(
      '[${DateTime.now().toIso8601String()}] cover-warm: covers=${keys.length} '
      'checked=$checked fetched=$fetched failed=${failed.length} '
      'ms=${watch.elapsedMilliseconds}\n',
    );
  }
}
