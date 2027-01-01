// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/app_sizes.dart';
import '../../../../constants/language_list.dart';
import '../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/misc/app_utils.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/search_field.dart';
import '../../../account/data/account_providers.dart';
import '../../data/extension_store_repository/extension_store_repository.dart';
import '../../domain/extension/extension_model.dart';
import '../../domain/extension_store/extension_store_model.dart';
import '../browse/browse_no_search_results.dart';
import '../browse/browse_section_grid.dart';
import '../extension_store/widgets/add_store_dialog.dart';
import 'controller/extension_actions.dart';
import 'controller/extension_controller.dart';
import 'widgets/extension_card.dart';
import 'widgets/extension_list_tile.dart';
import 'widgets/install_extension_file.dart';

class _EmptyExtensionsState extends ConsumerWidget {
  const _EmptyExtensionsState({required this.onRefresh});

  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(settledAccountAccessProvider);
    final canManageStores = access.allows(
      Enum$UserPermission.MANAGE_EXTENSION_STORES,
    );
    final canInstall = access.allows(
      Enum$UserPermission.INSTALL_EXTERNAL_EXTENSIONS,
    );
    final storeData = ref.watch(extensionStoreListProvider);
    final noStores =
        storeData.hasValue &&
        (storeData.value?.stores ?? const <ExtensionStore>[]).isEmpty;
    final showAddStore = noStores && canManageStores;

    return Emoticons(
      title: showAddStore
          ? context.l10n.extensionStoresEmpty
          : context.l10n.extensionListEmpty,
      button: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (showAddStore)
            FilledButton(
              onPressed: () => showAddStoreDialog(context, {
                ...?storeData.value?.stores.map((store) => store.indexUrl),
              }),
              child: Text(context.l10n.addExtensionStore),
            ),
          if (canInstall)
            OutlinedButton(
              onPressed: () => extensionFilePicker(ref, context),
              child: Text(context.l10n.installFromFile),
            ),
          TextButton(
            onPressed: () {
              // ignore: unused_result
              ref.refresh(extensionStoreListProvider.future);
              onRefresh();
            },
            child: Text(context.l10n.refresh),
          ),
        ],
      ),
    );
  }
}

class ExtensionScreen extends HookConsumerWidget {
  const ExtensionScreen({super.key});

  List<Widget> extensionSet({
    Key? key,
    required String title,
    required List<Extension>? extensions,
    Widget? headerTrailing,
    bool desktop = false,
  }) {
    final list = extensions ?? const [];
    if (list.isEmpty) return <Widget>[];
    return [
      SliverToBoxAdapter(
        child: desktop
            ? BrowseSectionHeading(
                title: title,
                count: list.length,
                trailing: headerTrailing,
              )
            : ListTile(title: Text(title), trailing: headerTrailing),
      ),
      if (desktop)
        BrowseCardGrid(
          key: key,
          itemCount: list.length,
          itemBuilder: (context, index) => ExtensionCard(
            key: ValueKey(list[index].pkgName),
            extension: list[index],
          ),
        )
      else
        SliverList(
          key: key,
          delegate: SliverChildBuilderDelegate(
            (context, index) => ExtensionListTile(
              key: ValueKey(list[index].pkgName),
              extension: list[index],
            ),
            childCount: list.length,
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final extensionMapData = ref.watch(extensionMapFilteredAndQueriedProvider);

    final extensionMap = {...?extensionMapData.value};
    final installed = extensionMap.remove("installed");
    final installedPublic = installed
        ?.where((extension) => !extension.isPrivate)
        .toList();
    final installedPrivate = installed
        ?.where((extension) => extension.isPrivate)
        .toList();
    final update = extensionMap.remove("update");
    final all = extensionMap.remove("all");

    refresh() => ref.read(extensionActionsProvider).refreshList();

    final updatingAll = useState(false);

    useEffect(() {
      // Effect bodies run during build; invalidating a provider there throws.
      if (extensionMapData.isNotLoading) {
        Future.microtask(() {
          if (context.mounted) refresh();
        });
      }
      return;
    }, []);

    useEffect(() {
      final toast = ref.read(toastProvider);
      if (toast != null) {
        extensionMapData.showToastOnError(toast, withMicrotask: true);
      }
      return;
    }, [extensionMapData.value]);

    final query = ref.watch(extensionQueryProvider);
    final desktop = context.usesDesktopShell;
    final body = extensionMapData.showUiWhenData(
      context,
      (data) {
        final hasVisible =
            installed.isNotBlank ||
            update.isNotBlank ||
            all.isNotBlank ||
            extensionMap.values.any((list) => list.isNotBlank);
        if (!hasVisible) {
          if (query.isNotBlank) return const BrowseNoSearchResults();
          return _EmptyExtensionsState(onRefresh: refresh);
        }
        final scrollView = CustomScrollView(
          slivers: [
            if (update.isNotBlank)
              ...extensionSet(
                key: const ValueKey("update"),
                title: languageMap["update"]?.displayName ?? "",
                extensions: update,
                desktop: desktop,
                headerTrailing: TextButton(
                  onPressed: updatingAll.value
                      ? null
                      : () async {
                          updatingAll.value = true;
                          await AppUtils.guard(
                            () => ref
                                .read(extensionActionsProvider)
                                .updateAll([
                                  for (final e in update ?? []) e.pkgName,
                                ]),
                            ref.read(toastProvider),
                          );
                          if (context.mounted) updatingAll.value = false;
                        },
                  child: Text(context.l10n.updateAll),
                ),
              ),
            if (installedPublic.isNotBlank)
              ...extensionSet(
                key: const ValueKey("installed"),
                title: languageMap["installed"]?.displayName ?? "",
                extensions: installedPublic,
                desktop: desktop,
              ),
            if (installedPrivate.isNotBlank)
              ...extensionSet(
                key: const ValueKey("private"),
                title: context.l10n.extensionInstalledPrivately,
                extensions: installedPrivate,
                desktop: desktop,
              ),
            if (all.isNotBlank)
              ...extensionSet(
                key: const ValueKey("all"),
                title: languageMap["all"]?.displayName ?? "",
                extensions: all,
                desktop: desktop,
              ),
            for (final k in extensionMap.keys)
              if (extensionMap[k].isNotBlank)
                ...extensionSet(
                  key: ValueKey(k),
                  title: languageMap[k]?.displayName ?? k,
                  extensions: extensionMap[k],
                  desktop: desktop,
                ),
          ],
        );
        return RefreshIndicator(
          onRefresh: refresh,
          child: desktop
              ? Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: scrollView,
                )
              : scrollView,
        );
      },
      refresh: refresh,
    );

    return Column(
      children: [
        if (!context.usesDesktopShell)
          SizedBox(
            width: context.windowSizeClass >= WindowSizeClass.expanded
                ? context.widthScale(scale: .5)
                : null,
            child: Padding(
              padding: KEdgeInsets.h16v4.size,
              child: SearchField(
                autofocus: false,
                labelText: context.l10n.searchForExtensions,
                initialText: ref.watch(extensionQueryProvider),
                onChanged: (val) =>
                    ref.read(extensionQueryProvider.notifier).update(val),
              ),
            ),
          ),
        Expanded(child: body),
      ],
    );
  }
}
