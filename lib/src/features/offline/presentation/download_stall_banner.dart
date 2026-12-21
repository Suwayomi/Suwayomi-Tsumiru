import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../utils/extensions/custom_extensions.dart';
import '../data/background/background_download_controller_shim.dart';
import '../data/offline_download_stall.dart';

class DownloadStallBanner extends ConsumerWidget {
  const DownloadStallBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reason = ref.watch(effectiveDownloadStallProvider);
    // OfflineStorageMissingBanner already surfaces missing SD card notices.
    if (reason == null || reason == 'storage_missing') {
      return const SizedBox.shrink();
    }
    return MaterialBanner(
      content: Text(switch (reason) {
        'wifi' => context.l10n.notificationDownloadsPausedWifi,
        'connection' => context.l10n.notificationDownloadsPausedNoServer,
        'budget' => context.l10n.notificationDownloadsPausedBudget,
        'background' => context.l10n.notificationDownloadsPausedBackground,
        'storage_missing' =>
          context.l10n.notificationDownloadsPausedStorageMissing,
        'storage_full' => context.l10n.notificationDownloadsPausedStorageFull,
        'storage_readonly' =>
          context.l10n.notificationDownloadsPausedStorageReadOnly,
        _ => context.l10n.notificationDownloadsPausedService,
      }),
      leading: const Icon(FluentIcons.cloud_off_24_regular),
      actions: [
        TextButton(
          onPressed: () => ref
              .read(backgroundDownloadControllerProvider)
              .requestStart(userInitiated: true),
          child: Text(context.l10n.retry),
        ),
      ],
    );
  }
}
