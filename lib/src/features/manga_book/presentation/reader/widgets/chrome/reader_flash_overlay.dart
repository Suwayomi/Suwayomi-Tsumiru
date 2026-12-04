// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/platform/eink_device.dart';
import '../../../../../settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import '../../../../../settings/presentation/reader/widgets/reader_general_prefs/reader_general_prefs.dart';

/// Every Nth page change flashes for flashDuration × 100ms; whiteBlack splits the duration evenly.
class ReaderFlashOverlay extends HookConsumerWidget {
  const ReaderFlashOverlay({
    super.key,
    required this.currentIndex,
    this.viewportJumpSignal,
  });

  final int currentIndex;
  final ValueListenable<int>? viewportJumpSignal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(flashOnPageChangeProvider).ifNull(false);
    final durationTicks = ref.watch(flashDurationProvider) ??
        DBKeys.flashDuration.initial as int;
    final interval = ref.watch(flashPageIntervalProvider) ??
        DBKeys.flashPageInterval.initial as int;
    final flashColor = ref.watch(flashColorKeyProvider) ??
        DBKeys.flashColor.initial as FlashColor;
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    final hasNativeRefresh = ref.watch(einkNativeRefreshActiveProvider);

    final enabledRef = useRef(enabled);
    enabledRef.value = enabled;
    final einkModeRef = useRef(einkMode);
    einkModeRef.value = einkMode;
    final durationTicksRef = useRef(durationTicks);
    durationTicksRef.value = durationTicks;
    final intervalRef = useRef(interval);
    intervalRef.value = interval;
    final flashColorRef = useRef(flashColor);
    flashColorRef.value = flashColor;
    final hasNativeRefreshRef = useRef(hasNativeRefresh);
    hasNativeRefreshRef.value = hasNativeRefresh;

    final color = useState<Color?>(null);
    final prevIndex = useRef<int?>(null);
    final timesCalled = useRef(0);
    final refreshGen = useValueNotifier(0);
    final pendingNativeRefresh = useRef(false);
    final suppressIndexTimer = useRef<Timer?>(null);
    final halfTimer = useRef<Timer?>(null);
    final endTimer = useRef<Timer?>(null);

    useEffect(
      () => () {
        pendingNativeRefresh.value = false;
        refreshGen.value++;
        suppressIndexTimer.value?.cancel();
        halfTimer.value?.cancel();
        endTimer.value?.cancel();
      },
      const [],
    );

    void showOverlayFlash() {
      if (!context.mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      halfTimer.value?.cancel();
      endTimer.value?.cancel();
      final selectedColor = flashColorRef.value;
      color.value =
          selectedColor == FlashColor.black ? Colors.black : Colors.white;
      final half = Duration(
        milliseconds: durationTicksRef.value * kFlashMsPerTick ~/ 2,
      );
      if (selectedColor == FlashColor.whiteBlack) {
        halfTimer.value = Timer(half, () {
          if (context.mounted) color.value = Colors.black;
        });
      }
      endTimer.value = Timer(half * 2, () {
        if (context.mounted) color.value = null;
      });
    }

    void onPageTurn() {
      if (!enabledRef.value) return;
      final flashNow = timesCalled.value % intervalRef.value.clamp(1, 10) == 0;
      timesCalled.value++;

      if (hasNativeRefreshRef.value) {
        if (!flashNow && !pendingNativeRefresh.value) return;
        pendingNativeRefresh.value = true;
        final gen = ++refreshGen.value;
        unawaited(() async {
          await waitForQuietFrames(cancel: refreshGen);
          if (!context.mounted || refreshGen.value != gen) return;
          pendingNativeRefresh.value = false;
          if (!enabledRef.value) return;
          if (WidgetsBinding.instance.lifecycleState !=
                  AppLifecycleState.resumed ||
              ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
          final ok = await einkFullRefresh();
          if (!ok &&
              context.mounted &&
              enabledRef.value &&
              refreshGen.value == gen) {
            showOverlayFlash();
          }
        }());
        return;
      }

      if (!flashNow) return;
      showOverlayFlash();
    }

    useEffect(() {
      final signal = viewportJumpSignal;
      if (signal == null) return null;
      void onJump() {
        if (!enabledRef.value || !einkModeRef.value) return;
        suppressIndexTimer.value?.cancel();
        suppressIndexTimer.value = Timer(
          const Duration(milliseconds: 150),
          () => suppressIndexTimer.value = null,
        );
        onPageTurn();
      }

      signal.addListener(onJump);
      return () => signal.removeListener(onJump);
    }, [viewportJumpSignal]);

    useEffect(() {
      final prev = prevIndex.value;
      prevIndex.value = currentIndex;
      // Initial mount isn't a page change.
      if (!enabled || prev == null || prev == currentIndex) return null;
      if (suppressIndexTimer.value != null) return null;
      onPageTurn();
      return null;
    }, [currentIndex]);

    if (color.value == null) return const SizedBox.shrink();
    return IgnorePointer(child: ColoredBox(color: color.value!));
  }
}
