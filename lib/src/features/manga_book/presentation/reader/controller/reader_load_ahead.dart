// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/platform/platform_runtime.dart';
import '../../../../settings/presentation/reader/widgets/reader_general_prefs/reader_general_prefs.dart';

const kLimitedPagesBehind = 1;
const kLimitedPagesAhead = 4;

bool supportsLoadAheadOnlyOverWifi() =>
    !kIsWeb && (isAndroidRuntime || Platform.isIOS);

bool isUnmeteredConnectivity(List<ConnectivityResult> results) =>
    results.contains(ConnectivityResult.wifi) ||
    results.contains(ConnectivityResult.ethernet);

final readerConnectivityProvider =
    StreamProvider.autoDispose<List<ConnectivityResult>>(
      (ref) {
        final controller = StreamController<List<ConnectivityResult>>();
        final connectivity = Connectivity();
        var closed = false;
        StreamSubscription<List<ConnectivityResult>>? sub;

        void emit(List<ConnectivityResult> results) {
          if (!closed && !controller.isClosed) controller.add(results);
        }

        unawaited(() async {
          try {
            emit(await connectivity.checkConnectivity());
          } catch (e, st) {
            if (!closed && !controller.isClosed) controller.addError(e, st);
          }
        }());

        sub = connectivity.onConnectivityChanged.listen(
          emit,
          onError: (Object _, StackTrace _) {},
        );

        ref.onDispose(() {
          closed = true;
          unawaited(sub?.cancel());
          unawaited(controller.close());
        });

        return controller.stream;
      },
      retry: (_, _) => null,
    );

final readerCanLoadAheadProvider = Provider.autoDispose<bool>((ref) {
  if (!supportsLoadAheadOnlyOverWifi()) return true;
  final wifiOnly = ref.watch(readerLoadAheadOnlyOverWifiProvider).ifNull(true);
  if (!wifiOnly) return true;
  return ref
      .watch(readerConnectivityProvider)
      .when(
        data: isUnmeteredConnectivity,
        loading: () => false,
        error: (_, _) => true,
      );
});

List<int> buildContinuousPrefetchOrder({
  required List<String> urls,
  required int startGlobalIndex,
  required bool canLoadAhead,
}) {
  if (urls.isEmpty) return const [];
  final start = startGlobalIndex.clamp(0, urls.length - 1);
  if (canLoadAhead) {
    return [
      for (var i = start; i < urls.length; i++) i,
      for (var i = start - 1; i >= 0; i--) i,
    ];
  }
  final lo = math.max(0, start - kLimitedPagesBehind);
  final hi = math.min(urls.length - 1, start + kLimitedPagesAhead);
  return [
    for (var i = start; i <= hi; i++) i,
    for (var i = start - 1; i >= lo; i--) i,
    for (var i = hi + 1; i < urls.length; i++)
      if (urls[i].startsWith('file:')) i,
    for (var i = lo - 1; i >= 0; i--)
      if (urls[i].startsWith('file:')) i,
  ];
}
