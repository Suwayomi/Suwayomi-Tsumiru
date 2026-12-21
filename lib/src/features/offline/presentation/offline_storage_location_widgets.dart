// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../routes/router_config.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../settings/search/settings_search_registry.dart';
import '../data/offline_media_storage.dart';
import '../data/offline_storage_location.dart';
import 'offline_settings_format.dart';

class OfflineStorageMissingBanner extends ConsumerWidget {
  const OfflineStorageMissingBanner({
    super.key,
    this.showSettingsAction = false,
  });

  final bool showSettingsAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = ref.watch(offlineMediaStateProvider);
    if (!media.isExternal || media.available) {
      return const SizedBox.shrink();
    }
    final container = ProviderScope.containerOf(context, listen: false);
    return MaterialBanner(
      leading: const Icon(FluentIcons.storage_24_regular),
      content: Text(context.l10n.offlineStorageCardMissingBanner),
      actions: [
        if (showSettingsAction)
          TextButton(
            onPressed: () => const DownloadsSettingsRoute(
              tab: 1,
              highlight: 'offlineStorageLocation',
            ).push(context),
            child: Text(context.l10n.offlineStorageLocation),
          ),
        TextButton(
          onPressed: () => retryMissingStorageMedia(container),
          child: Text(context.l10n.retry),
        ),
      ],
    );
  }
}

class OfflineStorageLocationTile extends ConsumerWidget {
  const OfflineStorageLocationTile({super.key});

  String _currentLabel(BuildContext context, OfflineMediaState? media) {
    if (media == null || !media.isExternal) {
      return context.l10n.offlineStorageInternal;
    }
    final label = media.config?.volumeLabel;
    if (label != null && label.isNotEmpty) return label;
    return context.l10n.offlineStorageSdCard;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final media = ref.watch(offlineMediaStateProvider);
    final volumes = ref.watch(androidStorageVolumesProvider).value ?? const [];
    return SettingsHighlightTarget(
      id: 'offlineStorageLocation',
      child: ListTile(
        title: Text(context.l10n.offlineStorageLocation),
        subtitle: Text(_currentLabel(context, media)),
        onTap: () => _openPicker(context, ref, media, volumes),
      ),
    );
  }

  Future<void> _openPicker(
    BuildContext context,
    WidgetRef ref,
    OfflineMediaState? media,
    List<OfflineStorageVolume> cachedVolumes,
  ) async {
    final container = ProviderScope.containerOf(context, listen: false);
    container.invalidate(androidStorageVolumesProvider);
    final volumes = await container.read(androidStorageVolumesProvider.future);
    final options = volumes.isNotEmpty ? volumes : cachedVolumes;
    if (!context.mounted || options.isEmpty) return;

    final currentId = media?.isExternal == true
        ? (media!.config?.volumeUuid ?? media.mediaRoot)
        : 'internal';

    final selected = await showDialog<OfflineStorageVolume>(
      context: context,
      animationStyle: context.motionStyle,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.offlineStorageLocation),
        content: RadioGroup<String>(
          groupValue: currentId,
          onChanged: (value) {
            final match = options.where((v) => v.id == value).firstOrNull;
            if (match != null) Navigator.pop(ctx, match);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final v in options)
                RadioListTile<String>(
                  value: v.id,
                  title: Text(
                    v.isExternal ? v.label : ctx.l10n.offlineStorageInternal,
                  ),
                  subtitle: v.freeBytes > 0
                      ? Text(
                          ctx.l10n.offlineStorageFreeSpace(
                            formatBytes(v.freeBytes),
                          ),
                        )
                      : null,
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  ctx.l10n.offlineStorageSdUninstallWarning,
                  style: ctx.textTheme.bodySmall?.copyWith(
                    color: ctx.theme.hintColor,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.l10n.cancel),
          ),
        ],
      ),
    );
    if (selected == null || selected.id == currentId || !context.mounted) {
      return;
    }

    final currentSession = container
        .read(authCredentialsStoreProvider.notifier)
        .captureSession();
    final lostCard = media?.isExternal == true && !media!.available;
    final totalBytes = lostCard
        ? 0
        : await totalDeviceDownloadBytesForSwitch(container);
    if (!context.mounted || !currentSession()) return;

    final targetName = selected.isExternal
        ? selected.label
        : context.l10n.offlineStorageInternal;
    final confirmBody = lostCard && !selected.isExternal
        ? context.l10n.offlineStorageSwitchLostCardConfirm
        : totalBytes > 0
        ? '${context.l10n.offlineStorageSwitchConfirmWithBytes(targetName, formatBytes(totalBytes))}'
              '${selected.isExternal ? '\n\n${context.l10n.offlineStorageSdUninstallWarning}' : ''}'
        : '${context.l10n.offlineStorageSwitchConfirmEmpty(targetName)}'
              '${selected.isExternal ? '\n\n${context.l10n.offlineStorageSdUninstallWarning}' : ''}';

    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: context.motionStyle,
      builder: (ctx) => AlertDialog(
        title: Text(
          lostCard && !selected.isExternal
              ? ctx.l10n.offlineStorageSwitchLostCardTitle
              : ctx.l10n.offlineStorageSwitchTitle,
        ),
        content: Text(confirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              totalBytes > 0 && !lostCard
                  ? ctx.l10n.offlineStorageClearAndSwitch
                  : ctx.l10n.offlineStorageSwitchAction,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted || !currentSession()) return;

    final navigator = Navigator.of(context, rootNavigator: true);
    var progressOpen = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      animationStyle: context.motionStyle,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    ).whenComplete(() => progressOpen = false);

    try {
      await switchOfflineStorageLocation(container, target: selected);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.offlineStorageSwitchFailed)),
        );
      }
    } finally {
      if (progressOpen && navigator.mounted && navigator.canPop()) {
        navigator.pop();
      }
    }
  }
}
