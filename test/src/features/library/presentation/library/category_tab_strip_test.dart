// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/library/presentation/library/widgets/category_tab_strip.dart';
import 'package:tsumiru/src/features/library/presentation/library/widgets/library_cover_size_slider.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

Future<void> _pumpStrip(
  WidgetTester tester,
  List<StripTab> tabs, {
  double width = 1400,
  required void Function(TabController controller) onController,
}) async {
  // Drive the strip width through the view: it fills the Scaffold body, so
  // LayoutBuilder measures the real width under test.
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: DefaultTabController(
          length: tabs.length,
          initialIndex: 0,
          child: Builder(
            builder: (context) {
              onController(DefaultTabController.of(context));
              return CategoryTabStrip(tabs: tabs);
            },
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

List<StripTab> _tabs(List<String> names) => [
  for (final name in names) (name: name, count: null),
];

void main() {
  group('CategoryTabStrip', () {
    testWidgets('12 categories at 1000 px overflow into More (N)', (
      tester,
    ) async {
      late TabController controller;
      final tabs = _tabs([for (var i = 0; i < 12; i++) 'Category $i']);
      await _pumpStrip(
        tester,
        tabs,
        width: 1000,
        onController: (c) => controller = c,
      );

      expect(tester.takeException(), isNull);
      final more = find.textContaining('More (', findRichText: true);
      expect(more, findsOneWidget);
      final label = tester.widget<RichText>(more).text.toPlainText();
      final hiddenCount = int.parse(
        RegExp(r'More \((\d+)\)').firstMatch(label)!.group(1)!,
      );
      expect(hiddenCount, greaterThan(0));
      expect(controller.index, 0);

      // Visible tabs + hidden == all tabs (hidden tabs have no widget,
      // so this runs while the menu is closed).
      var visible = 0;
      for (var i = 0; i < tabs.length; i++) {
        if (find.text(tabs[i].name, findRichText: true).evaluate().isNotEmpty) {
          visible++;
        }
      }
      expect(visible + hiddenCount, 12);

      // The menu lists exactly the hidden categories; picking the first
      // hidden one selects it.
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.byType(MenuItemButton), findsNWidgets(hiddenCount));
      await tester.tap(find.byType(MenuItemButton).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(controller.index, 12 - hiddenCount);
    });

    testWidgets(
      'trailing cover-size slider works without tabs, avoids overflow, and steps cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1000, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();

        Widget host(Widget strip, {Key? scopeKey}) => ProviderScope(
          key: scopeKey,
          overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: strip),
          ),
        );

        await tester.pumpWidget(
          host(
            const CategoryTabStrip(
              tabs: [],
              trailing: LibraryCoverSizeSlider(),
              trailingWidth: kLibraryCoverSizeSliderWidth,
            ),
            scopeKey: const ValueKey('empty'),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.widget<Slider>(find.byType(Slider)).value, 160.0);

        await tester.tap(find.byIcon(FluentIcons.image_20_regular));
        await tester.pumpAndSettle();
        expect(prefs.getDouble('gridMangaCoverMinWidth'), 170.0);

        await tester.tap(find.byIcon(FluentIcons.image_16_regular));
        await tester.pumpAndSettle();
        expect(prefs.containsKey('gridMangaCoverMinWidth'), isFalse);

        await prefs.setDouble('gridMangaCoverMinWidth', 500.0);
        final tabs = _tabs([for (var i = 0; i < 12; i++) 'Category $i']);
        await tester.pumpWidget(
          host(
            DefaultTabController(
              length: tabs.length,
              child: CategoryTabStrip(
                tabs: tabs,
                trailing: const LibraryCoverSizeSlider(),
                trailingWidth: kLibraryCoverSizeSliderWidth,
              ),
            ),
            scopeKey: const ValueKey('clamped'),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          tester.widget<Slider>(find.byType(Slider)).value,
          kLibraryCoverSizeMax,
        );
        expect(prefs.getDouble('gridMangaCoverMinWidth'), 500.0);
        final moreRect = tester.getRect(
          find.textContaining('More (', findRichText: true),
        );
        final sliderRect = tester.getRect(find.byType(LibraryCoverSizeSlider));
        expect(moreRect.right, lessThan(sliderRect.left));
      },
    );
  });
}
