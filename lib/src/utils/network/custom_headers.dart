// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// Merges custom headers without overwriting Authorization or Cookie; returns [headers].
Map<String, String> applyCustomHeaders(
  Map<String, String> headers, [
  Map<String, String>? custom,
]) {
  if (custom == null || custom.isEmpty) return headers;
  for (final entry in custom.entries) {
    final lower = entry.key.toLowerCase();
    if (lower == 'authorization' || lower == 'cookie') continue;
    headers[entry.key] = entry.value;
  }
  return headers;
}
