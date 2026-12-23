// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../utils/network/graphql_errors.dart';
import '../../../../../widgets/popup_widgets/pop_button.dart';
import '../../../../account/data/account_providers.dart';
import '../../../data/extension_store_repository/extension_store_repository.dart';
import '../../extension/controller/extension_actions.dart';

Future<void> showAddStoreDialog(BuildContext context, Set<String> existingUrls) =>
    showDialog<void>(
      context: context,
      builder: (_) => AddStoreDialog(existingUrls: existingUrls),
      animationStyle: context.motionStyle,
    );

/// Duplicate URLs use exact string equality, as required by the server.
class AddStoreDialog extends HookConsumerWidget {
  const AddStoreDialog({super.key, required this.existingUrls});

  final Set<String> existingUrls;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final url = useState('');
    final submitting = useState(false);
    final serverError = useState<String?>(null);

    final trimmed = url.value.trim();
    final isDuplicate = existingUrls.contains(trimmed);
    final canManage = ref
        .watch(settledAccountAccessProvider)
        .allows(Enum$UserPermission.MANAGE_EXTENSION_STORES);
    final canSubmit =
        canManage && trimmed.isNotEmpty && !isDuplicate && !submitting.value;

    Future<void> submit() async {
      submitting.value = true;
      serverError.value = null;
      try {
        await ref.read(extensionStoreRepositoryProvider).addStore(trimmed);
        if (context.mounted) {
          // ignore: unused_result
          ref.refresh(extensionStoreListProvider.future);
          // A failed list fetch shows on the Extensions tab when mounted, not as a store error.
          ref.read(extensionActionsProvider).refreshList().catchError((_) {});
          Navigator.pop(context);
        }
      } catch (e) {
        if (!context.mounted) return;
        // Server exceptions can contain HTML or stack traces; show only a clamped first line.
        final firstLine = isPermissionDenied(e)
            ? context.l10n.accountPermissionDenied
            : e.toString().split('\n').first;
        submitting.value = false;
        serverError.value = firstLine.length > 200
            ? firstLine.substring(0, 200)
            : firstLine;
      }
    }

    return AlertDialog(
      title: Text(context.l10n.addExtensionStore),
      content: TextField(
        controller: controller,
        autofocus: true,
        keyboardType: TextInputType.url,
        maxLines: 1,
        onChanged: (value) {
          url.value = value;
          if (serverError.value != null) serverError.value = null;
        },
        decoration: InputDecoration(
          labelText: context.l10n.storeIndexUrl,
          errorText: isDuplicate
              ? context.l10n.extensionStoreAlreadyExists
              : serverError.value,
        ),
      ),
      actions: [
        const PopButton(),
        ElevatedButton(
          onPressed: canSubmit ? submit : null,
          child: Text(
            submitting.value ? context.l10n.processing : context.l10n.add,
          ),
        ),
      ],
    );
  }
}
