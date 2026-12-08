// Copyright (c) 2023 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/db_keys.dart';
import '../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/misc/app_utils.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/popup_widgets/radio_list_popup.dart';
import '../../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../../account/data/account_providers.dart';
import '../../../library/data/default_category.dart';
import '../../../library/domain/category/category_model.dart';
import '../../../library/presentation/category/controller/edit_category_controller.dart';
import '../../../library/presentation/library/controller/library_controller.dart';
import '../../../manga_book/presentation/manga_details/widgets/add_to_library_category.dart';
import '../../../offline/data/server_reachability.dart';
import '../../data/source_repository/source_repository.dart';
import '../../domain/source/source_model.dart';
import '../source_manga_list/controller/source_manga_controller.dart';
import 'controller/source_preference_controller.dart';
import 'widgets/source_preference_to_widget.dart';

const _kUseGlobalDefaultCategory = -2;

class SourcePreferenceScreen extends HookConsumerWidget {
  const SourcePreferenceScreen({super.key, required this.sourceId});

  final String sourceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canManage = ref
        .watch(settledAccountAccessProvider)
        .allows(Enum$UserPermission.MANAGE_SOURCE_PREFERENCES);
    final sourceAsync = ref.watch(sourceProvider(sourceId));
    final source = sourceAsync.value;
    final topBar = showsMergedTopBar(context);
    final title = Text(
      source?.displayName ?? "",
      style: context.textTheme.titleLarge,
    );
    final scaffold = Scaffold(
      appBar: topBar ? null : AppBar(title: title),
      body: Column(
        children: [
          _SourceDefaultCategoryTile(
            sourceId: sourceId,
            sourceAsync: sourceAsync,
          ),
          if (source?.isConfigurable == true) ...[
            const Divider(height: 1),
            Expanded(
              child: _SourceExtensionPreferences(
                sourceId: sourceId,
                canManage: canManage,
              ),
            ),
          ],
        ],
      ),
    );
    return titleTopBarSlot(
      topBar: topBar,
      leading: detailNavigationBackButton(context),
      title: title,
      child: scaffold,
    );
  }
}

class _SourceDefaultCategoryTile extends HookConsumerWidget {
  const _SourceDefaultCategoryTile({
    required this.sourceId,
    required this.sourceAsync,
  });

  final String sourceId;
  final AsyncValue<SourceDto?> sourceAsync;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saving = useState(false);
    final offline =
        ref.watch(viewOfflineNowProvider) ||
        ref.watch(serverUnreachableProvider);
    final categories = ref.watch(categoryControllerProvider).value ?? const [];
    final specialCategoryId = ref.watch(settledDefaultCategoryIdProvider);
    final globalDefault =
        ref.watch(libraryDefaultCategoryProvider) ??
        DBKeys.libraryDefaultCategory.initial as int;

    final assignableCategories = specialCategoryId == null
        ? const <CategoryDto>[]
        : categories.where((c) => c.id != specialCategoryId).toList();
    final globalMatch = assignableCategories
        .where((c) => c.id == globalDefault)
        .firstOrNull;
    final defaultCatLabel =
        categories
            .where((c) => c.id == specialCategoryId)
            .firstOrNull
            ?.name ??
        context.l10n.defaultCategoryOption;
    final globalLabel = globalDefault == 0
        ? defaultCatLabel
        : globalDefault == -1 || globalMatch == null
        ? context.l10n.alwaysAsk
        : globalMatch.name;

    final source = sourceAsync.value;
    final sourcePref = source?.defaultCategory;
    final matchedSource = sourcePref == null
        ? null
        : matchSourceDefaultCategory(sourcePref, assignableCategories);

    final int selectedValue;
    final String? subtitle;
    if (offline) {
      selectedValue = _kUseGlobalDefaultCategory;
      subtitle = context.l10n.offlineViewBannerTitle;
    } else if (sourceAsync.hasError) {
      selectedValue = _kUseGlobalDefaultCategory;
      subtitle = context.l10n.accountPermissionsUnavailable;
    } else if (source == null || specialCategoryId == null) {
      selectedValue = _kUseGlobalDefaultCategory;
      subtitle = null;
    } else if (sourcePref == null) {
      selectedValue = _kUseGlobalDefaultCategory;
      subtitle = context.l10n.useGlobalDefaultWithValue(globalLabel);
    } else if (sourcePref.id == -1) {
      selectedValue = -1;
      subtitle = context.l10n.alwaysAsk;
    } else if (sourcePref.id == 0) {
      selectedValue = 0;
      subtitle = defaultCatLabel;
    } else if (matchedSource != null) {
      selectedValue = matchedSource.id;
      subtitle = matchedSource.name;
    } else {
      selectedValue = -1;
      subtitle = context.l10n.alwaysAsk;
    }

    final enabled =
        !offline &&
        !saving.value &&
        !sourceAsync.hasError &&
        source != null &&
        specialCategoryId != null;

    return ListTile(
      enabled: enabled,
      title: Text(context.l10n.defaultCategoryOnAdd),
      subtitle: subtitle == null ? null : Text(subtitle),
      onTap: !enabled
          ? null
          : () => showDialog<void>(
              context: context,
              animationStyle: context.motionStyle,
              builder: (dialogContext) => RadioListPopup<int>(
                title: context.l10n.defaultCategoryOnAdd,
                optionList: [
                  _kUseGlobalDefaultCategory,
                  -1,
                  0,
                  ...assignableCategories
                      .where((c) => c.id != 0)
                      .map((c) => c.id),
                ],
                value: selectedValue,
                getOptionTitle: (v) => switch (v) {
                  _kUseGlobalDefaultCategory => context.l10n.useGlobalDefault,
                  0 => defaultCatLabel,
                  -1 => context.l10n.alwaysAsk,
                  _ => assignableCategories
                      .firstWhere((c) => c.id == v)
                      .name,
                },
                onChange: (picked) async {
                  Navigator.pop(dialogContext);
                  final unchanged =
                      picked == selectedValue &&
                      (sourcePref == null ||
                          sourcePref.id <= 0 ||
                          (matchedSource != null &&
                              matchedSource.id == sourcePref.id &&
                              matchedSource.name == sourcePref.name));
                  if (unchanged) return;
                  final SourceDefaultCategory? nextValue = switch (picked) {
                    _kUseGlobalDefaultCategory => null,
                    -1 => (id: -1, name: null),
                    0 => (id: 0, name: null),
                    _ => (
                      id: picked,
                      name: assignableCategories
                          .firstWhere((c) => c.id == picked)
                          .name,
                    ),
                  };
                  saving.value = true;
                  try {
                    await AppUtils.guard(
                      () => ref
                          .read(sourceRepositoryProvider)
                          .setSourceDefaultCategory(sourceId, nextValue),
                      ref.read(toastProvider),
                    );
                    if (context.mounted) {
                      ref.invalidate(sourceProvider(sourceId));
                    }
                  } finally {
                    if (context.mounted) saving.value = false;
                  }
                },
              ),
            ),
    );
  }
}

class _SourceExtensionPreferences extends ConsumerWidget {
  const _SourceExtensionPreferences({
    required this.sourceId,
    required this.canManage,
  });

  final String sourceId;
  final bool canManage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preferenceProvider = baseSourcePreferenceListProvider(sourceId);
    final networkPreferences = ref.watch(preferenceProvider);
    final preferences = networkPreferences.value;
    return networkPreferences.showUiWhenData(
      context,
      (data) => Column(
        children: [
          if (!canManage)
            ListTile(subtitle: Text(context.l10n.accountPermissionDenied)),
          Expanded(
            child: ListView.builder(
              itemBuilder: (context, index) {
                final sourcePreference = preferences?[index];
                if (sourcePreference == null) return const SizedBox.shrink();
                return SourcePreferenceToWidget(
                  enabled: canManage,
                  key: ValueKey("Source-preference-$index"),
                  index: index,
                  sourcePreference: sourcePreference,
                  onChanged: (value) async {
                    await AppUtils.guard(
                      () => ref
                          .read(sourceRepositoryProvider)
                          .updateSourcePreferenceById(
                            sourceId,
                            value.copyWith(position: index),
                          ),
                      ref.read(toastProvider),
                    );
                    if (context.mounted) ref.invalidate(preferenceProvider);
                  },
                );
              },
              itemCount: preferences?.length ?? 0,
            ),
          ),
        ],
      ),
    );
  }
}
