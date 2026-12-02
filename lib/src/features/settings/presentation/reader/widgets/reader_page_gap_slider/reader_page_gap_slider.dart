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
import '../../../../widgets/slider_setting_tile/slider_setting_tile.dart';

class ReaderPageGapSlider extends HookConsumerWidget {
  const ReaderPageGapSlider({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(webUiSettingsProvider).hasValue) {
      return const SizedBox.shrink();
    }
    final stored = ref.watch(pageGapProvider);
    final webUiSettings = ref.read(webUiSettingsProvider.notifier);
    final toast = ref.read(toastProvider);
    return AsyncReaderPageGapSlider(
      value: stored ?? 16,
      onChanged: (next) => AppUtils.guard(
        () => webUiSettings.write('pageGap', encodeWebUiInt(next)),
        toast,
      ),
    );
  }
}

class AsyncReaderPageGapSlider extends HookConsumerWidget {
  const AsyncReaderPageGapSlider({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final int value;
  final ValueSetter<int> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = useState(value);
    useEffect(() {
      current.value = value;
      return null;
    }, [value]);
    final debounce = useRef<Timer?>(null);
    final pending = useRef<int?>(null);

    void commit(int next) {
      current.value = next;
      pending.value = next;
      debounce.value?.cancel();
      debounce.value = Timer(kDebounceDuration, () {
        pending.value = null;
        onChanged(next);
      });
    }

    useEffect(() {
      return () {
        debounce.value?.cancel();
        final flush = pending.value;
        pending.value = null;
        if (flush != null) onChanged(flush);
      };
    }, const []);

    return SliderSettingTile(
      title: context.l10n.pageGap,
      value: current.value.toDouble(),
      getSliderLabel: (val) => '${val.round()} px',
      onChanged: (val) => commit(val.round().clamp(0, 20)),
      defaultValue: 16,
      min: 0,
      max: 20,
    );
  }
}
