// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:ui';

/// Persisted desktop window state. Size is in logical pixels.
class WindowGeometry {
  final Size? size;
  final bool maximized;
  const WindowGeometry({this.size, this.maximized = false});
}

Size clampToMin(Size size, Size min) => Size(
      size.width < min.width ? min.width : size.width,
      size.height < min.height ? min.height : size.height,
    );

/// Sanity cap against corrupted prefs.
const double _kMaxDimension = 8192;

Size fitWithin(Size size, Size bounds) => Size(
      size.width > bounds.width ? bounds.width : size.width,
      size.height > bounds.height ? bounds.height : size.height,
    );

/// Clamp saved sizes to min and to [max]; invalid values use fallback.
Size resolveRestoreSize(
  WindowGeometry? saved, {
  required Size fallback,
  required Size min,
  Size? max,
}) {
  final s = saved?.size;
  final size = s == null ||
          !s.isFinite ||
          s.width <= 0 ||
          s.height <= 0 ||
          s.width > _kMaxDimension ||
          s.height > _kMaxDimension
      ? fallback
      : clampToMin(s, min);
  return max == null ? size : fitWithin(size, max);
}

/// Do not persist maximized dimensions as the restore size.
bool shouldPersistSize({required bool isMaximized}) => !isMaximized;
