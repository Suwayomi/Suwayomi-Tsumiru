// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/network/server_instance_lock.dart';
import '../../../widgets/popup_widgets/confirm_action.dart';
import '../../settings/presentation/connection/prompt_sign_in.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../data/other_server_at_address.dart';
import '../data/server_reachability.dart';

/// Says that another Suwayomi answers at the server's address, and lets the
/// user accept it when it is theirs, such as after a reinstall.
class OtherServerBanner extends ConsumerWidget {
  const OtherServerBanner({super.key, this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(otherServerAtAddressProvider)) {
      return const SizedBox.shrink();
    }
    return MaterialBanner(
      content: Text(context.l10n.otherServerAtAddress),
      leading: const Icon(FluentIcons.server_24_regular),
      actions: [
        TextButton(
          onPressed: () => _confirmUse(context, ref),
          child: Text(context.l10n.otherServerUse),
        ),
        if (onRetry != null)
          TextButton(
            onPressed: () {
              ServerInstanceLock.instance.recheckRefused();
              ref.read(viewOfflineNowProvider.notifier).set(false);
              ref.read(serverUnreachableProvider.notifier).set(false);
              onRetry!();
            },
            child: Text(context.l10n.refresh),
          ),
      ],
    );
  }

  Future<void> _confirmUse(BuildContext context, WidgetRef ref) async {
    final confirmed = await confirmAction(
      context,
      title: context.l10n.otherServerConfirmTitle,
      message: context.l10n.otherServerConfirmMessage,
      action: context.l10n.otherServerUse,
    );
    if (!confirmed || !context.mounted) return;
    stayOnConnectionAfterIdentityChange();
    await ref.read(serverExternalUrlProvider.notifier).acceptServerAtAddress();
  }
}
