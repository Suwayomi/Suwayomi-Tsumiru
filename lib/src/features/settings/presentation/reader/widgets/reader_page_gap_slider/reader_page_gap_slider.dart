// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../constants/app_constants.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/misc/app_utils.dart';
import '../../../../../../utils/misc/toast/toast.dart';
import '../../../../../../utils/webui_meta/webui_meta_codec.dart';
import '../../../../../../utils/webui_meta/webui_settings.dart';
import '../../../../../manga_book/presentation/reader/controller/reader_settings_model.dart';
import '../../../../widgets/slider_setting_tile/slider_setting_tile.dart';

class ReaderPageGapSlider extends HookConsumerWidget {
  const ReaderPageGapSlider({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = ref.watch(pageGapProvider);
    final preview = useState<int?>(null);
    final debounce = useRef<Timer?>(null);
    final value = preview.value ?? stored ?? 16;

    void commit(int next) {
      preview.value = next;
      debounce.value?.cancel();
      debounce.value = Timer(kDebounceDuration, () {
        preview.value = null;
        AppUtils.guard(
          () => ref
              .read(webUiSettingsProvider.notifier)
              .write('pageGap', encodeWebUiInt(next)),
          ref.read(toastProvider),
        );
      });
    }

    return SliderSettingTile(
      title: context.l10n.pageGap,
      value: value.toDouble(),
      getSliderLabel: (val) => '${val.round()} px',
      onChanged: (val) => commit(val.round().clamp(0, 20)),
      defaultValue: 16,
      min: 0,
      max: 20,
    );
  }
}

class AsyncReaderPageGapSlider extends HookConsumerWidget {
  const AsyncReaderPageGapSlider({super.key, required this.mangaId});

  final int mangaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gap = ref.watch(readerSettingsModelProvider(mangaId)).pageGap;
    final preview = useState<int?>(null);
    final debounce = useRef<Timer?>(null);
    final value = preview.value ?? gap;

    void commit(int next) {
      preview.value = next;
      debounce.value?.cancel();
      debounce.value = Timer(kDebounceDuration, () {
        preview.value = null;
        ref.read(readerSettingsModelProvider(mangaId).notifier).setPageGap(next);
      });
    }

    return SliderSettingTile(
      title: context.l10n.pageGap,
      value: value.toDouble(),
      getSliderLabel: (val) => '${val.round()} px',
      onChanged: (val) => commit(val.round().clamp(0, 20)),
      defaultValue: 16,
      min: 0,
      max: 20,
    );
  }
}
