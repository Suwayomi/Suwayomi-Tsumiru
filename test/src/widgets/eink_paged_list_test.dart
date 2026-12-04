// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/widgets/eink_paging/eink_paged_list.dart';

Widget _harness(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: child),
);

Widget _itemPage(BuildContext context, List<String> pageItems, int _) =>
    ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: pageItems.length,
      itemBuilder: (_, i) => SizedBox(height: 100, child: Text(pageItems[i])),
    );

void main() {
  testWidgets(
    'slices items into exact pages and navigates by footer, go-to-page, swipe, and keys',
    (tester) async {
      tester.view.physicalSize = const Size(400, 349);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final items = List.generate(12, (i) => 'Item $i');
      await tester.pumpWidget(
        _harness(
          EinkPagedList<String>(
            items: items,
            capacityFor: (c) => einkListCapacity(100, c),
            pageBuilder: _itemPage,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page 1 of 4'), findsOneWidget);
      expect(find.text('Item 0'), findsOneWidget);
      expect(find.text('Item 2'), findsOneWidget);
      expect(find.text('Item 3'), findsNothing);

      await tester.tap(find.byIcon(FluentIcons.chevron_right_20_regular));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 4'), findsOneWidget);
      expect(find.text('Item 3'), findsOneWidget);
      expect(find.text('Item 5'), findsOneWidget);

      await tester.tap(
        find.byIcon(FluentIcons.chevron_double_right_20_regular),
      );
      await tester.pumpAndSettle();
      expect(find.text('Page 4 of 4'), findsOneWidget);
      expect(find.text('Item 9'), findsOneWidget);
      expect(find.text('Item 11'), findsOneWidget);

      await tester.tap(find.byIcon(FluentIcons.chevron_double_left_20_regular));
      await tester.pumpAndSettle();
      expect(find.text('Page 1 of 4'), findsOneWidget);

      await tester.tap(find.text('Page 1 of 4'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '3');
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      expect(find.text('Page 3 of 4'), findsOneWidget);
      expect(find.text('Item 6'), findsOneWidget);

      await tester.drag(find.text('Item 6'), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(find.text('Page 4 of 4'), findsOneWidget);

      await tester.drag(find.text('Item 9'), const Offset(-120, 0));
      await tester.pumpAndSettle();
      expect(find.text('Page 1 of 4'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 4'), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.pumpAndSettle();
      expect(find.text('Page 1 of 4'), findsOneWidget);
    },
  );

  testWidgets(
    'preserves position across resize and pins selected item when bottom bar shrinks viewport',
    (tester) async {
      tester.view.physicalSize = const Size(400, 449);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final items = List.generate(12, (i) => 'Item $i');
      Widget buildPaged({Widget? bottomBar, int? pinItemIndex}) => _harness(
        EinkPagedList<String>(
          items: items,
          capacityFor: (c) => einkListCapacity(100, c),
          pageBuilder: _itemPage,
          bottomBar: bottomBar,
          pinItemIndex: pinItemIndex,
        ),
      );

      await tester.pumpWidget(buildPaged());
      await tester.pumpAndSettle();
      expect(find.text('Page 1 of 3'), findsOneWidget);

      await tester.tap(find.byIcon(FluentIcons.chevron_right_20_regular));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 3'), findsOneWidget);
      expect(find.text('Item 4'), findsOneWidget);

      tester.view.physicalSize = const Size(400, 349);
      await tester.pumpAndSettle();
      expect(find.text('Page 2 of 4'), findsOneWidget);
      expect(find.text('Item 4'), findsOneWidget);
      expect(find.text('Item 5'), findsOneWidget);

      await tester.pumpWidget(
        buildPaged(bottomBar: const SizedBox(height: 100), pinItemIndex: 5),
      );
      await tester.pumpAndSettle();
      expect(find.text('Page 3 of 6'), findsOneWidget);
      expect(find.text('Item 5'), findsOneWidget);
    },
  );

  testWidgets(
    'loads server pages at tail, surfaces retry on error, and recovers on retry',
    (tester) async {
      tester.view.physicalSize = const Size(400, 349);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      var loadCalls = 0;
      Widget buildPaged({
        required List<String> items,
        required bool hasMore,
        Object? error,
      }) => _harness(
        EinkPagedList<String>(
          items: items,
          capacityFor: (c) => einkListCapacity(100, c),
          pageBuilder: _itemPage,
          hasMore: hasMore,
          loadMoreError: error,
          onLoadMore: () => loadCalls++,
        ),
      );

      final firstTwoPages = List.generate(6, (i) => 'Item $i');
      await tester.pumpWidget(buildPaged(items: firstTwoPages, hasMore: true));
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);

      await tester.tap(find.byIcon(FluentIcons.chevron_right_20_regular));
      await tester.pumpAndSettle();
      expect(find.text('Page 2'), findsOneWidget);

      await tester.tap(find.byIcon(FluentIcons.chevron_right_20_regular));
      await tester.pump();
      expect(find.text('Page 3'), findsOneWidget);
      expect(loadCalls, 1);

      await tester.pumpWidget(
        buildPaged(
          items: firstTwoPages,
          hasMore: true,
          error: 'Network failed',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Network failed'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(loadCalls, 2);

      await tester.pumpWidget(
        buildPaged(items: List.generate(9, (i) => 'Item $i'), hasMore: false),
      );
      await tester.pumpAndSettle();
      expect(find.text('Page 3 of 3'), findsOneWidget);
      expect(find.text('Item 6'), findsOneWidget);
      expect(find.text('Item 8'), findsOneWidget);
    },
  );
}
