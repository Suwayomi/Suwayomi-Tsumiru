// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../utils/mixin/shared_preferences_client_mixin.dart';

part 'reader_paged_prefs.g.dart';


@riverpod
class ImageScaleTypeKey extends _$ImageScaleTypeKey
    with SharedPreferenceEnumClientMixin<ImageScaleType> {
  @override
  ImageScaleType? build() =>
      initialize(DBKeys.imageScaleType, enumList: ImageScaleType.values);
}

@riverpod
class ZoomStartKey extends _$ZoomStartKey
    with SharedPreferenceEnumClientMixin<ZoomStart> {
  @override
  ZoomStart? build() =>
      initialize(DBKeys.zoomStart, enumList: ZoomStart.values);
}

@riverpod
class PageLayoutKey extends _$PageLayoutKey
    with SharedPreferenceEnumClientMixin<PageLayout> {
  @override
  PageLayout? build() =>
      initialize(DBKeys.pageLayout, enumList: PageLayout.values);
}

@riverpod
class CenterMarginTypeKey extends _$CenterMarginTypeKey
    with SharedPreferenceEnumClientMixin<CenterMarginType> {
  @override
  CenterMarginType? build() =>
      initialize(DBKeys.centerMarginType, enumList: CenterMarginType.values);
}

@riverpod
class LandscapeZoom extends _$LandscapeZoom
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.landscapeZoom);
}

@riverpod
class NavigateToPan extends _$NavigateToPan
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.navigateToPan);
}

@riverpod
class InvertDoublePages extends _$InvertDoublePages
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.invertDoublePages);
}

@riverpod
class OffsetDoublePages extends _$OffsetDoublePages
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.offsetDoublePages);
}

@riverpod
class CropBorders extends _$CropBorders with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.cropBorders);
}

// Shared with the long-strip section (one key for both).

@riverpod
class SmallerTapZones extends _$SmallerTapZones
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.smallerTapZones);
}

@riverpod
class AnimatePageTransitions extends _$AnimatePageTransitions
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.animatePageTransitions);
}


@riverpod
class DualPageSplitPaged extends _$DualPageSplitPaged
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.dualPageSplitPaged);
}

@riverpod
class DualPageInvertPaged extends _$DualPageInvertPaged
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.dualPageInvertPaged);
}

@riverpod
class RotateWidePages extends _$RotateWidePages
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.rotateWidePages);
}

@riverpod
class RotateWideInvert extends _$RotateWideInvert
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.rotateWideInvert);
}

@riverpod
class TrueDualPageSpread extends _$TrueDualPageSpread
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.trueDualPageSpread);
}

/// Default of the Split tall images setting: on for Android, off elsewhere.
///
/// Pages over the GPU texture limit are always cut into strips as tall as the
/// limit allows, whatever this setting says. Turning it on additionally forces
/// pages drawn taller than two screens into strips of at most two screens (and
/// at most tallPageMaxStripHeight source rows), to keep memory low. Strips are
/// never downscaled. See tallPageStripHeight.
///
/// On Android the strips come from the native region decoder, so the saving is
/// cheap. iOS and desktop go through a full Dart decode (about 1.2 s per page)
/// and desktops usually have memory to spare, so it is opt-in there.
bool get splitTallImagesDefault =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Settings save their default the first time they are read, so iOS and
/// desktop installs that opened the reader before Split tall images became
/// opt-in there still hold the old `true`. Drop it once, so the platform
/// default applies; a value saved as `false` is the new default anyway.
Future<void> migrateSplitTallImagesDefault(
  SharedPreferences prefs, {
  bool? isWeb,
  TargetPlatform? platform,
}) async {
  const migratedKey = 'splitTallImagesDefaultOffMigrated';
  if (prefs.getBool(migratedKey) == true) return;
  final web = isWeb ?? kIsWeb;
  final android = (platform ?? defaultTargetPlatform) == TargetPlatform.android;
  if (!web && !android && prefs.getBool(DBKeys.splitTallImages.name) == true) {
    await prefs.remove(DBKeys.splitTallImages.name);
  }
  await prefs.setBool(migratedKey, true);
}

@riverpod
class SplitTallImages extends _$SplitTallImages
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() =>
      initialize(DBKeys.splitTallImages, initial: splitTallImagesDefault);
}
