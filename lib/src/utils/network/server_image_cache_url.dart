// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'server_file_url.dart';

/// The URL a server image is cached under: the same file reached through the
/// LAN or the external address must share one cache entry, or every switch
/// between them refetches every cover, over mobile data when away from home.
///
/// Images are fetched from the active address; only their key uses
/// [stableBaseUrl] (the external address), which does not change with the
/// network. Absolute image URLs are left as they are.
String serverImageCacheUrl({
  required String path,
  required String? activeBaseUrl,
  required String? stableBaseUrl,
  required int? port,
  required bool addPort,
  required bool appendApiToUrl,
}) => serverFileUrl(
  path: path,
  baseUrl: (stableBaseUrl == null || stableBaseUrl.isEmpty)
      ? activeBaseUrl
      : stableBaseUrl,
  port: port,
  addPort: addPort,
  appendApiToUrl: appendApiToUrl,
);
