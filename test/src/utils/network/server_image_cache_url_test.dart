// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/utils/network/server_image_cache_url.dart';

void main() {
  const external = 'https://manga.example.com';
  const lan = 'http://192.168.1.10:4567';
  const cover = '/api/v1/manga/12/thumbnail';

  String keyFrom(String? active, {String? stable = external}) =>
      serverImageCacheUrl(
        path: cover,
        activeBaseUrl: active,
        stableBaseUrl: stable,
        port: null,
        addPort: false,
        appendApiToUrl: false,
      );

  test('the LAN and external addresses share one cache URL', () {
    expect(keyFrom(lan), keyFrom(external));
    expect(keyFrom(lan), '$external$cover');
  });

  test('falls back to the active address without an external one', () {
    expect(keyFrom(lan, stable: null), '$lan$cover');
    expect(keyFrom(lan, stable: ''), '$lan$cover');
  });

  test('absolute image URLs keep their own address', () {
    expect(
      serverImageCacheUrl(
        path: 'https://cdn.example.org/cover.jpg',
        activeBaseUrl: lan,
        stableBaseUrl: external,
        port: null,
        addPort: false,
        appendApiToUrl: false,
      ),
      'https://cdn.example.org/cover.jpg',
    );
  });
}
