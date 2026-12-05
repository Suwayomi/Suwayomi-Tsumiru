// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../../widgets/popup_widgets/pop_button.dart';

class BackupMissingDialog extends StatelessWidget {
  const BackupMissingDialog({
    super.key,
    required this.missingSources,
    required this.missingTrackers,
  });
  final Set<String> missingSources;
  final Set<String> missingTrackers;
  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (missingSources.isNotBlank) ...[
              Text(
                context.l10n.missingExtension,
                style: context.textTheme.titleMedium,
              ),
              ...missingSources.map(
                (e) => ListTile(
                  leading: const Icon(FluentIcons.puzzle_piece_24_regular),
                  title: Text(e),
                ),
              ),
            ],
            if (missingTrackers.isNotBlank) ...[
              Text(
                context.l10n.missingTrackers,
                style: context.textTheme.titleMedium,
              ),
              ...missingTrackers.map(
                (e) => ListTile(
                  leading: const Icon(FluentIcons.person_accounts_24_regular),
                  title: Text(e),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        PopButton(popText: context.l10n.cancel),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.l10n.restore),
        ),
      ],
    );
  }
}
