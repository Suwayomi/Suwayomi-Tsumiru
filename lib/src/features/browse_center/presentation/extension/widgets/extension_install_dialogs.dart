// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/app_utils.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/compact_switch.dart';
import '../../../../../widgets/popup_widgets/confirm_action.dart';
import '../../../../../widgets/popup_widgets/pop_button.dart';
import '../../../../account/data/account_providers.dart';
import '../../../../account/domain/account_access.dart';
import '../../../domain/extension/extension_model.dart';
import '../controller/extension_controller.dart';

Future<bool?> askInstallPrivately(
  BuildContext context,
  WidgetRef ref,
  String name,
) async {
  final supported = await AppUtils.guard(
    () => ref.read(privateInstallsSupportedProvider.future),
    ref.read(toastProvider),
  );
  if (supported == null) return null;
  if (!supported) return false;
  if (!context.mounted) return null;
  var privately = false;
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(context.l10n.extensionInstallTitle(name)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        content: CompactSwitchListTile(
          title: Text(context.l10n.extensionInstallPrivately),
          value: privately,
          onChanged: (value) => setState(() => privately = value),
        ),
        actions: [
          const PopButton(),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, privately),
            child: Text(context.l10n.install),
          ),
        ],
      ),
    ),
    animationStyle: context.motionStyle,
  );
}

extension ExtensionPrivacyRules on Extension {
  bool showsUninstall(AccountAccess access) =>
      !isPrivate || isPrivateOwner || access.canEditRoles;

  bool showsReinstall(AccountAccess access) =>
      !isPrivate || (isPrivateOwner && !access.canEditRoles);
}

Future<bool> confirmExtensionUninstall(
  BuildContext context,
  WidgetRef ref,
  Extension extension,
) {
  final message = extension.isPrivate
      ? (ref.read(settledAccountAccessProvider).canEditRoles
            ? context.l10n.confirmUninstallPrivateAdminMessage
            : context.l10n.confirmUninstallPrivateMessage)
      : context.l10n.confirmUninstallMessage;
  return confirmAction(
    context,
    title: context.l10n.uninstall,
    message: message,
    action: context.l10n.uninstall,
  );
}
