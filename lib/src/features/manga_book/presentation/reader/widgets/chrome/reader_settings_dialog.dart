// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart' hide useTabController;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_hooks/material_hooks.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../utils/theme/brand.dart';
import '../../../../../../widgets/touch_tab_pager.dart';
import '../../controller/reader_preview_channel.dart';
import '../../controller/reader_settings_model.dart';
import 'tabs/custom_filter_tab.dart';
import 'tabs/general_tab.dart';
import 'tabs/reading_mode_tab.dart';

part 'reader_settings_dialog.g.dart';

typedef ReaderSettingsPreviewState = ({Color scrim, bool chromeHidden});

/// Live-preview state driven by the sheet's tab: the Custom-filter tab clears
/// the scrim and hides the chrome so the page shows.
@riverpod
class ReaderSettingsPreview extends _$ReaderSettingsPreview {
  static const ReaderSettingsPreviewState _shown =
      (scrim: Colors.black54, chromeHidden: false);
  static const ReaderSettingsPreviewState _pageVisible =
      (scrim: Colors.transparent, chromeHidden: true);

  @override
  ReaderSettingsPreviewState build() => _shown;

  void onTabChanged(int index) => state = index == 2 ? _pageVisible : _shown;
}

/// Keep the modal barrier blocking gestures even when its colour is transparent.
class _ReaderSettingsSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _ReaderSettingsSheetRoute({
    required super.builder,
    super.capturedThemes,
    super.barrierLabel,
    super.sheetAnimationStyle,
    Color initialBarrierColor = Colors.black54,
  }) : _barrierColor = initialBarrierColor,
       super(
          isScrollControlled: true,
          useSafeArea: true,
          backgroundColor: Colors.transparent,
        );

  Color _barrierColor;

  @override
  Color get barrierColor => _barrierColor;

  set barrierColor(Color value) {
    if (value == _barrierColor) return;
    _barrierColor = value;
    if (isActive) changedInternalState();
  }
}

/// Restore preview state once on every dismiss path through Future.whenComplete.
Future<void> showReaderSettingsSheet({
  required BuildContext context,
  required WidgetRef ref,
  required int mangaId,
  required ValueNotifier<bool> visibility,
  required ValueNotifier<double> readerPadding,
}) {
  final navigator = Navigator.of(context);
  final flat = BrandColors.of(context).flat;
  final route = _ReaderSettingsSheetRoute<void>(
    barrierLabel: MaterialLocalizations.of(context).scrimLabel,
    capturedThemes:
        InheritedTheme.capture(from: context, to: navigator.context),
    sheetAnimationStyle: context.motionStyle,
    initialBarrierColor: flat ? Colors.transparent : Colors.black54,
    builder: (_) => ReaderSettingsDialog(
      mangaId: mangaId,
      readerPadding: readerPadding,
    ),
  );

  final wasVisible = visibility.value;
  final subscription = ref.listenManual(
    readerSettingsPreviewProvider,
    (_, next) {
      route.barrierColor = flat ? Colors.transparent : next.scrim;
      visibility.value = next.chromeHidden ? false : wasVisible;
    },
  );

  var dismissed = false;
  void dismiss() {
    if (dismissed) return;
    dismissed = true;
    subscription.close();
    // Clear global drafts even after disposal so the next reader cannot inherit them.
    final brightnessDraft = readerBrightnessPreview.value;
    final colorDraft = readerColorFilterPreview.value;
    readerBrightnessPreview.value = null;
    readerColorFilterPreview.value = null;
    // Reader gone (e.g. volume-key chapter change) → ref is dead.
    if (!context.mounted) return;
    // Commit any slider draft interrupted by sheet dismissal.
    final model = ref.read(readerSettingsModelProvider(mangaId).notifier);
    if (brightnessDraft != null) model.setCustomBrightnessValue(brightnessDraft);
    if (colorDraft != null) model.setColorFilterValue(colorDraft);
    visibility.value = wasVisible;
    ref.invalidate(readerSettingsPreviewProvider);
  }

  return navigator.push(route).whenComplete(dismiss);
}

class ReaderSettingsDialog extends HookConsumerWidget {
  const ReaderSettingsDialog({
    super.key,
    required this.mangaId,
    required this.readerPadding,
  });

  final int mangaId;

  /// Share the live padding notifier so slider changes update the open reader.
  final ValueNotifier<double> readerPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tabController = useTabController(initialLength: 3);
    useEffect(() {
      void onTab() => ref
          .read(readerSettingsPreviewProvider.notifier)
          .onTabChanged(tabController.index);
      tabController.addListener(onTab);
      return () => tabController.removeListener(onTab);
    }, [tabController]);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.7,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      // Do not attach the sheet controller to multiple tabs; each tab owns its scroll view.
      builder: (context, _) => Material(
        color: context.theme.colorScheme.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          side: BrandColors.of(context).flat
              ? BorderSide(color: context.theme.colorScheme.outline)
              : BorderSide.none,
        ),
        child: Column(
          children: [
            Container(
              width: 32,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                color: context.theme.colorScheme.onSurfaceVariant
                    .withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            TabBar(
              controller: tabController,
              tabs: [
                Tab(text: context.l10n.readerMode),
                Tab(text: context.l10n.general),
                Tab(text: context.l10n.customFilter),
              ],
            ),
            Expanded(
              child: TouchTabPager(
                controller: tabController,
                children: [
                  ReadingModeTab(
                    mangaId: mangaId,
                    readerPadding: readerPadding,
                  ),
                  GeneralTab(mangaId: mangaId),
                  CustomFilterTab(mangaId: mangaId),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
