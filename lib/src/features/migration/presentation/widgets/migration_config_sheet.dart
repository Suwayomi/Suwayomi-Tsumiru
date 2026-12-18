// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../widgets/compact_switch.dart';
import '../../domain/migration_models.dart';

class MigrationRunConfig {
  const MigrationRunConfig({
    required this.migrateChapters,
    required this.migrateCategories,
    required this.migrateTracking,
    required this.migrateReaderSettings,
    required this.migrateOfflineSettings,
    required this.migrateDownloads,
    required this.deleteOldDownloads,
    required this.hideUnmatched,
    required this.hideWithoutUpdates,
    required this.deepSearch,
  });

  final bool migrateChapters;
  final bool migrateCategories;
  final bool migrateTracking;
  final bool migrateReaderSettings;
  final bool migrateOfflineSettings;
  final bool migrateDownloads;
  final bool deleteOldDownloads;
  final bool hideUnmatched;
  final bool hideWithoutUpdates;
  final bool deepSearch;
  static const defaults = MigrationRunConfig(
    migrateChapters: true,
    migrateCategories: true,
    migrateTracking: true,
    migrateReaderSettings: true,
    migrateOfflineSettings: true,
    migrateDownloads: false,
    deleteOldDownloads: false,
    hideUnmatched: false,
    hideWithoutUpdates: false,
    deepSearch: false,
  );

  MigrationOption toOption({required bool deleteSource}) => MigrationOption(
    migrateChapters: migrateChapters,
    migrateCategories: migrateCategories,
    migrateTracking: migrateTracking,
    migrateReaderSettings: migrateReaderSettings,
    migrateOfflineSettings: migrateOfflineSettings,
    migrateDownloads: migrateDownloads,
    deleteOldDownloads: deleteOldDownloads,
    deleteSource: deleteSource,
  );

  MigrationRunConfig copyWith({
    bool? migrateChapters,
    bool? migrateCategories,
    bool? migrateTracking,
    bool? migrateReaderSettings,
    bool? migrateOfflineSettings,
    bool? migrateDownloads,
    bool? deleteOldDownloads,
    bool? hideUnmatched,
    bool? hideWithoutUpdates,
    bool? deepSearch,
  }) => MigrationRunConfig(
    migrateChapters: migrateChapters ?? this.migrateChapters,
    migrateCategories: migrateCategories ?? this.migrateCategories,
    migrateTracking: migrateTracking ?? this.migrateTracking,
    migrateReaderSettings: migrateReaderSettings ?? this.migrateReaderSettings,
    migrateOfflineSettings:
        migrateOfflineSettings ?? this.migrateOfflineSettings,
    migrateDownloads: migrateDownloads ?? this.migrateDownloads,
    deleteOldDownloads: deleteOldDownloads ?? this.deleteOldDownloads,
    hideUnmatched: hideUnmatched ?? this.hideUnmatched,
    hideWithoutUpdates: hideWithoutUpdates ?? this.hideWithoutUpdates,
    deepSearch: deepSearch ?? this.deepSearch,
  );
}

class MigrationConfigSheet extends HookWidget {
  const MigrationConfigSheet({
    super.key,
    required this.isSingleEntry,
    required this.onStart,
    this.showSearchOptions = true,
    this.initialConfig = MigrationRunConfig.defaults,
  });

  final bool isSingleEntry;
  final bool showSearchOptions;
  final MigrationRunConfig initialConfig;
  final void Function(MigrationRunConfig config, String? extraSearchQuery)
  onStart;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final config = useState(initialConfig);
    final extraSearch = useTextEditingController();

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: MigrationConfigOptions(
              config: config.value,
              onChanged: (value) => config.value = value,
              extraSearch: extraSearch,
              showSearchOptions: showSearchOptions,
              showBulkOptions: !isSingleEntry,
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () {
                  final q = extraSearch.text.trim();
                  onStart(
                    config.value,
                    q.isEmpty ? null : q,
                  );
                },
                child: Text(l10n.migrationContinue),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlagChip extends StatelessWidget {
  const _FlagChip({
    required this.label,
    required this.selected,
    required this.onSelected,
    required this.width,
  });

  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    child: FilterChip(
      label: SizedBox(
        width: double.infinity,
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      selected: selected,
      onSelected: onSelected,
      showCheckmark: true,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    ),
  );
}

class MigrationConfigOptions extends StatelessWidget {
  const MigrationConfigOptions({
    super.key,
    required this.config,
    required this.onChanged,
    required this.extraSearch,
    this.showSearchOptions = true,
    this.showBulkOptions = true,
  });

  final MigrationRunConfig config;
  final ValueChanged<MigrationRunConfig> onChanged;
  final TextEditingController extraSearch;
  final bool showSearchOptions;
  final bool showBulkOptions;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = context.theme;
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Text(
              l10n.migrationDataToMigrateHeader,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth < 260
                    ? constraints.maxWidth
                    : (constraints.maxWidth - 8) / 2;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _FlagChip(
                      width: width,
                      label: l10n.migrateChapters,
                      selected: config.migrateChapters,
                      onSelected: (v) =>
                          onChanged(config.copyWith(migrateChapters: v)),
                    ),
                    _FlagChip(
                      width: width,
                      label: l10n.migrateCategories,
                      selected: config.migrateCategories,
                      onSelected: (v) =>
                          onChanged(config.copyWith(migrateCategories: v)),
                    ),
                    _FlagChip(
                      width: width,
                      label: l10n.migrateTracking,
                      selected: config.migrateTracking,
                      onSelected: (v) =>
                          onChanged(config.copyWith(migrateTracking: v)),
                    ),
                    _FlagChip(
                      width: width,
                      label: l10n.migrateReaderSettings,
                      selected: config.migrateReaderSettings,
                      onSelected: (v) =>
                          onChanged(config.copyWith(migrateReaderSettings: v)),
                    ),
                    _FlagChip(
                      width: width,
                      label: l10n.migrateOfflineSettings,
                      selected: config.migrateOfflineSettings,
                      onSelected: (v) =>
                          onChanged(config.copyWith(migrateOfflineSettings: v)),
                    ),
                    _FlagChip(
                      width: width,
                      label: l10n.migrateDownloads,
                      selected: config.migrateDownloads,
                      onSelected: (v) =>
                          onChanged(config.copyWith(migrateDownloads: v)),
                    ),
                  ],
                );
              },
            ),
          ),
          const SizedBox(height: 8),
          CompactSwitchListTile(
            title: Text(l10n.migrationDeleteOldDownloads),
            value: config.deleteOldDownloads,
            onChanged: (v) =>
                onChanged(config.copyWith(deleteOldDownloads: v)),
          ),
          if (showSearchOptions) Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: TextField(
              controller: extraSearch,
              decoration: InputDecoration(
                labelText: l10n.migrationAdditionalSearchQuery,
                helperText: l10n.migrationAdditionalSearchQueryHint,
                border: const OutlineInputBorder(),
              ),
            ),
          ),
          if (showBulkOptions) ...[
            CompactSwitchListTile(
              title: Text(l10n.migrationHideUnmatched),
              value: config.hideUnmatched,
              onChanged: (v) => onChanged(config.copyWith(hideUnmatched: v)),
            ),
            CompactSwitchListTile(
              title: Text(l10n.migrationHideWithoutUpdates),
              subtitle: Text(l10n.migrationHideWithoutUpdatesSubtitle),
              value: config.hideWithoutUpdates,
              onChanged: (v) =>
                  onChanged(config.copyWith(hideWithoutUpdates: v)),
            ),
            if (showSearchOptions)
              CompactSwitchListTile(
                title: Text(l10n.migrationDeepSearch),
                subtitle: Text(l10n.migrationDeepSearchSubtitle),
                value: config.deepSearch,
                onChanged: (v) => onChanged(config.copyWith(deepSearch: v)),
              ),
          ],
        ],
      ),
    );
  }
}
