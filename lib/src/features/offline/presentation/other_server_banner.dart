// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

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

/// Says that another Suwayomi answers at the server's address. Usually the
/// device is on another network where that private address is someone else's,
/// so only the connection settings, with [canAccept], offer to use it: it may
/// be the user's own server after a reinstall.
class OtherServerBanner extends ConsumerWidget {
  const OtherServerBanner({super.key, this.onRetry, this.canAccept = false});

  final VoidCallback? onRetry;
  final bool canAccept;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(otherServerAtAddressProvider)) {
      return const SizedBox.shrink();
    }
    return MaterialBanner(
      content: Text(context.l10n.otherServerAtAddress),
      leading: const Icon(FluentIcons.server_24_regular),
      actions: [
        if (canAccept)
          TextButton(
            onPressed: () => _confirmUse(context, ref),
            child: Text(context.l10n.otherServerUse),
          ),
        TextButton(
          onPressed: () => _refresh(ref),
          child: Text(context.l10n.refresh),
        ),
      ],
    );
  }

  void _refresh(WidgetRef ref) {
    final onRetry = this.onRetry;
    if (onRetry == null) {
      unawaited(ref.read(otherServerAtAddressProvider.notifier).checkAgain());
      return;
    }
    ServerInstanceLock.instance.recheckRefused();
    ref.read(viewOfflineNowProvider.notifier).set(false);
    ref.read(serverUnreachableProvider.notifier).set(false);
    onRetry();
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
