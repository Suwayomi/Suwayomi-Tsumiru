// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/features/browse_center/data/source_repository/graphql/__generated__/query.graphql.dart';
import 'package:tsumiru/src/features/browse_center/domain/filter/filter_model.dart';
import 'package:tsumiru/src/features/browse_center/presentation/source_manga_list/widgets/desktop_source_filter_fields.dart';
import 'package:tsumiru/src/features/browse_center/presentation/source_manga_list/widgets/source_manga_filter.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/webui_meta/saved_search_filters.dart';

Map<String, dynamic> _group(String name, List<Map<String, dynamic>> filters) =>
    {'__typename': 'GroupFilter', 'name': name, 'groupState': filters};

Map<String, dynamic> _tag(String name) => {
  '__typename': 'TriStateFilter',
  'name': name,
  'tristate': 'IGNORE',
};

List<Filter> _filters(List<Map<String, dynamic>> groups) =>
    Query$SourceFilterById$source.fromJson({
      '__typename': 'SourceType',
      'filters': [
        {'__typename': 'HeaderFilter', 'name': 'Options'},
        _group('Tags', groups),
      ],
    }).filters;

void main() {
  testWidgets('Nested tags preserve their positions and saved selections', (
    tester,
  ) async {
    final filters = _filters([
      _group('A', [_tag('Action'), _tag('Adventure')]),
      _group('B', [_tag('Boxing')]),
    ]);
    final saved = filtersFromWebUi([
      {
        'type': 'triState',
        'positions': [1, 0, 1],
        'state': 'INCLUDE',
      },
    ]);
    List<FilterChange>? submitted;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SourceMangaFilter(
          sourceId: '1',
          filters: filters,
          appliedChanges: saved,
          onSubmitted: (changes) => submitted = changes,
          onReset: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final label in ['Tags', 'A', 'Adventure', 'B', 'Boxing']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byType(FilledButton));
    expect(filtersToWebUi(submitted!), [
      {
        'type': 'triState',
        'positions': [1, 0, 1],
        'state': 'EXCLUDE',
      },
      {
        'type': 'triState',
        'positions': [1, 1, 0],
        'state': 'INCLUDE',
      },
    ]);
    expect(savedSearchFitsSource(filters, submitted!), isTrue);
  });

  testWidgets(
    'desktop keeps tags usable beside groups beyond the query depth',
    (tester) async {
      final filters = _filters([
        _group('By letter', [
          _group('A', [
            {'__typename': 'GroupFilter'},
            _tag('Adventure'),
          ]),
        ]),
      ]);
      List<FilterChange>? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 416,
              child: DesktopSourceFilterField(
                filter: filters.last,
                currentChanges: const [],
                onChanged: (changes) => selected = changes,
              ),
            ),
          ),
        ),
      );
      for (final label in ['By letter', 'A', 'Adventure']) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(filtersToWebUi([selected!.single.copyWith(position: 1)]), [
        {
          'type': 'triState',
          'positions': [1, 0, 0, 1],
          'state': 'INCLUDE',
        },
      ]);
    },
  );
}
