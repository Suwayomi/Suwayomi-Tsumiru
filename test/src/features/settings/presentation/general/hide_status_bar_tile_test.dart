// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/settings/presentation/general/general_screen.dart';
import 'package:tsumiru/src/features/settings/presentation/general/widgets/hide_status_bar_tile.dart';
import 'package:tsumiru/src/features/settings/search/settings_search_registry.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

const _settingId = 'hideStatusBarLargePortrait';
const _tabletPortrait = Size(768, 1024);
const _duoPortrait = Size(669, 951);
const _landscape = Size(1024, 768);
const _phonePortrait = Size(466, 678);
const _systemUiChannel = MethodChannel('tsumiru/system_ui');
const _setMode = 'SystemChrome.setEnabledSystemUIMode';
const _setOverlays = 'SystemChrome.setEnabledSystemUIOverlays';

Future<ProviderContainer> _settings({bool? enabled}) async {
  SharedPreferences.setMockInitialValues({
    DBKeys.hideStatusBarLargePortrait.name: ?enabled,
  });
  final prefs = await SharedPreferences.getInstance();
  return ProviderContainer.test(
    overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
  );
}

List<MethodCall> _recordSystemUi(
  WidgetTester tester, {
  Future<void>? Function()? onEdgeToEdge,
}) {
  final calls = <MethodCall>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    // Flutter dispatches manual mode through the overlays method.
    if (call.method == _setOverlays || call.method == _setMode) {
      calls.add(call);
    }
    if (call.method == _setMode &&
        call.arguments == 'SystemUiMode.edgeToEdge') {
      await onEdgeToEdge?.call();
    }
    return null;
  });
  messenger.setMockMethodCallHandler(_systemUiChannel, (call) async {
    calls.add(call);
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_systemUiChannel, null);
  });
  return calls;
}

void _expectStatusBar(List<MethodCall> calls, List<bool> hiddenStates) {
  expect(calls.map((call) => [call.method, call.arguments]), [
    for (final hidden in hiddenStates)
      if (defaultTargetPlatform == TargetPlatform.android) ...[
        [_setMode, 'SystemUiMode.edgeToEdge'],
        [
          'setStatusBarHidden',
          {'hidden': hidden},
        ],
      ] else
        [
          _setOverlays,
          [if (!hidden) 'SystemUiOverlay.top', 'SystemUiOverlay.bottom'],
        ],
  ]);
}

Future<void> _pumpPolicy(WidgetTester tester, ProviderContainer container) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = _tabletPortrait;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        home: AppSystemUiPolicy(child: SizedBox.shrink()),
      ),
    ),
  );
}

void main() {
  test('large portrait requires 600 logical pixels and a taller window', () {
    expect(isLargePortrait(_tabletPortrait), isTrue);
    expect(isLargePortrait(_duoPortrait), isTrue);
    expect(isLargePortrait(const Size(600, 601)), isTrue);
    expect(isLargePortrait(const Size(599, 601)), isFalse);
    expect(isLargePortrait(_landscape), isFalse);
    expect(isLargePortrait(_phonePortrait), isFalse);
    expect(isLargePortrait(const Size(600, 600)), isFalse);
  });

  test('overlapping readers notify only when ownership changes', () {
    final container = ProviderContainer.test();
    final changes = <bool>[];
    container.listen(
      readerOwnsSystemUiProvider,
      (_, owns) => changes.add(owns),
      fireImmediately: true,
    );
    final owners = container.read(readerOwnsSystemUiProvider.notifier);
    final first = Object();
    final second = Object();

    owners.acquire(first);
    owners.acquire(first);
    owners.acquire(second);
    owners.release(first);
    owners.release(first);
    expect(container.read(readerOwnsSystemUiProvider), isTrue);
    expect(changes, [false, true]);

    owners.release(second);
    owners.release(second);
    expect(container.read(readerOwnsSystemUiProvider), isFalse);
    expect(changes, [false, true, false]);
  });

  test('queued ownership changes are safe after container disposal', () async {
    final container = ProviderContainer();
    final owners = container.read(readerOwnsSystemUiProvider.notifier);
    final first = Object();
    owners.acquire(first);
    final acquire = Future.microtask(() => owners.acquire(Object()));
    final release = Future.microtask(() => owners.release(first));

    container.dispose();
    await Future.wait([acquire, release]);
  });

  testWidgets(
    'applies the preference as the window changes',
    (tester) async {
      final calls = _recordSystemUi(tester);
      final container = await _settings();
      await _pumpPolicy(tester, container);
      expect(calls, isEmpty);

      final preference = container.read(
        hideStatusBarLargePortraitProvider.notifier,
      );
      preference.update(true);
      await tester.pump();
      tester.view.physicalSize = _landscape;
      await tester.pump();
      tester.view.physicalSize = _duoPortrait;
      await tester.pump();
      tester.view.physicalSize = _phonePortrait;
      await tester.pump();
      tester.view.physicalSize = _tabletPortrait;
      await tester.pump();
      preference.update(false);
      await tester.pump();

      _expectStatusBar(calls, [true, false, true, false, true, false]);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'leaves system UI alone at startup on desktop',
    (tester) async {
      final calls = _recordSystemUi(tester);
      await _pumpPolicy(tester, await _settings(enabled: true));
      expect(calls, isEmpty);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets('reapplies the portrait preference after the last reader', (
    tester,
  ) async {
    final calls = _recordSystemUi(tester);
    final container = await _settings(enabled: true);
    await _pumpPolicy(tester, container);
    _expectStatusBar(calls, [true]);

    final owners = container.read(readerOwnsSystemUiProvider.notifier);
    final preference = container.read(
      hideStatusBarLargePortraitProvider.notifier,
    );
    final first = Object();
    final second = Object();
    owners.acquire(first);
    await tester.pump();
    preference.update(false);
    await tester.pump();
    tester.view.physicalSize = _landscape;
    await tester.pump();
    preference.update(true);
    await tester.pump();
    tester.view.physicalSize = _tabletPortrait;
    await tester.pump();
    owners.acquire(second);
    owners.release(first);
    await tester.pump();
    _expectStatusBar(calls, [true]);

    owners.release(second);
    await tester.pump();
    _expectStatusBar(calls, [true, true]);
  });

  testWidgets('restores both overlays after the reader with preference off', (
    tester,
  ) async {
    final calls = _recordSystemUi(tester);
    final container = await _settings();
    final owners = container.read(readerOwnsSystemUiProvider.notifier);
    final token = Object();
    owners.acquire(token);
    await _pumpPolicy(tester, container);
    expect(calls, isEmpty);

    owners.release(token);
    await tester.pump();
    _expectStatusBar(calls, [false]);
  });

  testWidgets('restores overlays when ownership changes between frames', (
    tester,
  ) async {
    final calls = _recordSystemUi(tester);
    final container = await _settings();
    await _pumpPolicy(tester, container);
    expect(calls, isEmpty);

    final owners = container.read(readerOwnsSystemUiProvider.notifier);
    final token = Object();
    owners.acquire(token);
    owners.release(token);
    await tester.pump();
    _expectStatusBar(calls, [false]);
  });

  testWidgets('reader acquisition cancels a pending Android status bar write', (
    tester,
  ) async {
    final edgeToEdge = Completer<void>();
    final calls = _recordSystemUi(
      tester,
      onEdgeToEdge: () => edgeToEdge.future,
    );
    final pending = applyAppSystemUi(hideStatusBar: true);
    await tester.pump();
    expect(calls.single.arguments, 'SystemUiMode.edgeToEdge');

    final container = ProviderContainer.test();
    container.read(readerOwnsSystemUiProvider.notifier).acquire(Object());
    edgeToEdge.complete();
    await pending;
    expect(calls, hasLength(1));
  });

  testWidgets('only the newest Android policy writes status bar visibility', (
    tester,
  ) async {
    final firstEdgeToEdge = Completer<void>();
    var edgeToEdgeCalls = 0;
    final calls = _recordSystemUi(
      tester,
      onEdgeToEdge: () =>
          edgeToEdgeCalls++ == 0 ? firstEdgeToEdge.future : null,
    );
    final pending = applyAppSystemUi(hideStatusBar: true);
    await tester.pump();
    expect(calls.single.arguments, 'SystemUiMode.edgeToEdge');

    await applyAppSystemUi(hideStatusBar: false);
    firstEdgeToEdge.complete();
    await pending;
    _expectStatusBar(calls.skip(1).toList(), [false]);
  });

  testWidgets('Android resumes the applied policy only while the app owns UI', (
    tester,
  ) async {
    final calls = _recordSystemUi(tester);
    final container = await _settings(enabled: true);
    await _pumpPolicy(tester, container);
    _expectStatusBar(calls, [true]);

    void resume() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    resume();
    await tester.pump();
    _expectStatusBar(calls, [true, true]);

    final owners = container.read(readerOwnsSystemUiProvider.notifier);
    final token = Object();
    owners.acquire(token);
    resume();
    await tester.pump();
    _expectStatusBar(calls, [true, true]);

    container.read(hideStatusBarLargePortraitProvider.notifier).update(false);
    owners.release(token);
    await tester.pump();
    _expectStatusBar(calls, [true, true, false]);

    resume();
    await tester.pump();
    _expectStatusBar(calls, [true, true, false, false]);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  ]) {
    testWidgets('General and settings search agree as the window changes', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = await _settings();
      var resultIds = <String>[];
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, child) {
                resultIds = matchSettingsEntries(
                  entries: generalSettingsSearchEntries,
                  l: AppLocalizations.of(context)!,
                  query: 'hide status bar in portrait',
                  isVisible: (entry) => entry.visible(ref, context),
                ).map((entry) => entry.id).toList();
                return child!;
              },
              child: const GeneralScreen(),
            ),
          ),
        ),
      );
      final tile = find.byType(HideStatusBarTile);
      final mobile =
          platform == TargetPlatform.android || platform == TargetPlatform.iOS;
      for (final (size, largeWindow) in [
        (const Size(400, 800), false),
        (_phonePortrait, false),
        (const Size(600, 800), true),
        (_duoPortrait, true),
        (const Size(800, 600), true),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        final visible = mobile && largeWindow;
        expect(canHideStatusBar(size.shortestSide), visible, reason: '$size');
        expect(tile, visible ? findsOneWidget : findsNothing, reason: '$size');
        expect(resultIds, visible ? [_settingId] : <String>[], reason: '$size');
      }
      if (mobile) {
        final parent = tester.widget<SettingsHighlightTarget>(
          find.ancestor(
            of: tile,
            matching: find.byType(SettingsHighlightTarget),
          ),
        );
        expect(parent.id, _settingId);
        expect(container.read(hideStatusBarLargePortraitProvider), isFalse);
        await tester.tap(find.text('Hide status bar in portrait'));
        await tester.pumpAndSettle();
        expect(container.read(hideStatusBarLargePortraitProvider), isTrue);
        final prefs = container.read(sharedPreferencesProvider);
        expect(prefs.getBool(_settingId), isTrue);

        await tester.tap(find.text('Hide status bar in portrait'));
        await tester.pumpAndSettle();
        expect(container.read(hideStatusBarLargePortraitProvider), isFalse);
        expect(prefs.getBool(_settingId), isFalse);
      }
    }, variant: TargetPlatformVariant({platform}));
  }
}
