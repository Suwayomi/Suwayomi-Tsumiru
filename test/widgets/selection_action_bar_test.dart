// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/widgets/selection_action_bar.dart';
import 'package:tsumiru/src/widgets/side_inset_safe_area.dart';

Future<void> _pumpBar(
  WidgetTester tester, {
  bool clearsSystemNav = false,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(932, 1356);
  // The ambient padding omits the bottom inset while the view retains it.
  tester.view.padding = const FakeViewPadding(right: 168);
  tester.view.viewPadding = const FakeViewPadding(right: 168, bottom: 68);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      home: SideInsetSafeArea(
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SelectionActionBar(
              clearsSystemNav: clearsSystemNav,
              actions: const [Text('Action')],
            ),
          ),
        ),
      ),
    ),
  );
}

double _bottomGap(WidgetTester tester) =>
    tester.getRect(find.byType(SelectionActionBar)).bottom -
    tester.getRect(find.byType(Card)).bottom;

void main() {
  testWidgets('implicit bottom clearance follows the side-column slot', (
    tester,
  ) async {
    await _pumpBar(tester);
    expect(_bottomGap(tester), 8 + 34);

    tester.view.physicalSize = const Size(1356, 1356);
    await tester.pumpAndSettle();
    expect(_bottomGap(tester), 8);

    tester.view.physicalSize = const Size(932, 1356);
    tester.view.padding = const FakeViewPadding();
    tester.view.viewPadding = const FakeViewPadding(bottom: 68);
    await tester.pumpAndSettle();
    expect(_bottomGap(tester), 8);
  });

  testWidgets('explicit bottom clearance applies once with a side column', (
    tester,
  ) async {
    await _pumpBar(tester, clearsSystemNav: true);
    expect(_bottomGap(tester), 8 + 34);

    tester.view.padding = const FakeViewPadding();
    tester.view.viewPadding = const FakeViewPadding(bottom: 68);
    await tester.pumpAndSettle();
    expect(_bottomGap(tester), 8 + 34);
  });
}
