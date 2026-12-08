// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/controller/reader_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/reader_screen.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/general/widgets/hide_status_bar_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/webui_meta/webui_settings.dart';

const _systemUiChannel = MethodChannel('tsumiru/system_ui');
const _edgeToEdge = 'SystemUiMode.edgeToEdge';
const _immersive = 'SystemUiMode.immersiveSticky';
const _ios = TargetPlatformVariant({TargetPlatform.iOS});

class _EmptyManga extends MangaWithId {
  @override
  Future<MangaDto?> build({required int mangaId}) async => null;
}

class _EmptyWebUiSettings extends WebUiSettings {
  @override
  Future<Map<String, String>> build() async => {};
}

class _PopObserver extends NavigatorObserver {
  int pops = 0;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => pops++;
}

Future<
  ({
    GoRouter router,
    ProviderContainer container,
    List<List<Object?>> overlays,
    List<Object?> androidCalls,
    _PopObserver observer,
  })
>
_pumpReaderApp(
  WidgetTester tester, {
  required bool hideStatusBar,
  bool readerFullscreen = true,
  Size size = const Size(768, 1024),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  final overlays = <List<Object?>>[];
  final androidCalls = <Object?>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemChrome.setEnabledSystemUIOverlays') {
      overlays.add(call.arguments as List<Object?>);
    }
    if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
      androidCalls.add(call.arguments);
    }
    return null;
  });
  messenger.setMockMethodCallHandler(_systemUiChannel, (call) async {
    androidCalls.add([call.method, call.arguments]);
    return null;
  });
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(_systemUiChannel, null);
  });

  SharedPreferences.setMockInitialValues({
    DBKeys.hideStatusBarLargePortrait.name: hideStatusBar,
    DBKeys.readerFullscreen.name: readerFullscreen,
  });
  final prefs = await SharedPreferences.getInstance();
  final container = ProviderContainer.test(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      webUiSettingsProvider.overrideWith(_EmptyWebUiSettings.new),
      offlineActiveProvider.overrideWithValue(false),
      mangaWithIdProvider(mangaId: 1).overrideWith(_EmptyManga.new),
      for (final id in [1, 2]) ...[
        chapterProvider(chapterId: id).overrideWithBuild((ref, _) => null),
        chapterPagesProvider(chapterId: id).overrideWith((ref) => null),
        localKoSyncProgressProvider(chapterId: id).overrideWith((ref) => null),
      ],
    ],
  );
  final observer = _PopObserver();
  final router = GoRouter(
    observers: [observer],
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Scaffold()),
      GoRoute(
        path: '/reader/:chapter',
        builder: (_, state) => ReaderScreen(
          mangaId: 1,
          chapterId: int.parse(state.pathParameters['chapter']!),
        ),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (_, child) => AppSystemUiPolicy(child: child!),
      ),
    ),
  );
  return (
    router: router,
    container: container,
    overlays: overlays,
    androidCalls: androidCalls,
    observer: observer,
  );
}

void main() {
  testWidgets('chapter replacement keeps ownership until router.go exits', (
    tester,
  ) async {
    final (:router, :container, :overlays, :observer, androidCalls: _) =
        await _pumpReaderApp(tester, hideStatusBar: false);
    final ownership = <bool>[];
    container.listen(readerOwnsSystemUiProvider, (_, owns) {
      ownership.add(owns);
    });
    expect(overlays, isEmpty);

    router.push<void>('/reader/1');
    await tester.pumpAndSettle();
    expect(ownership, [true]);

    router.pushReplacement<void>('/reader/2');
    await tester.pumpAndSettle();
    expect(tester.widget<ReaderScreen>(find.byType(ReaderScreen)).chapterId, 2);
    expect(ownership, [true]);
    expect(overlays, isEmpty);

    router.go('/');
    await tester.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsNothing);
    expect(observer.pops, 1);
    expect(ownership, [true, false]);
    expect(overlays, [
      ['SystemUiOverlay.top', 'SystemUiOverlay.bottom'],
    ]);
  }, variant: _ios);

  testWidgets('disposing the reader without a pop restores both overlays', (
    tester,
  ) async {
    final (:router, :container, :overlays, :observer, androidCalls: _) =
        await _pumpReaderApp(tester, hideStatusBar: false);
    router.push<void>('/reader/1');
    await tester.pumpAndSettle();
    expect(container.read(readerOwnsSystemUiProvider), isTrue);
    expect(overlays, isEmpty);

    final readerContext = tester.element(find.byType(ReaderScreen));
    Navigator.of(readerContext).removeRoute(ModalRoute.of(readerContext)!);
    await tester.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsNothing);
    expect(observer.pops, 0);
    expect(container.read(readerOwnsSystemUiProvider), isFalse);
    expect(overlays, [
      ['SystemUiOverlay.top', 'SystemUiOverlay.bottom'],
    ]);
  }, variant: _ios);

  testWidgets('pop reapplies the portrait policy during the exit transition', (
    tester,
  ) async {
    final (:router, :container, :overlays, observer: _, androidCalls: _) =
        await _pumpReaderApp(tester, hideStatusBar: true);
    router.push<void>('/reader/1');
    await tester.pumpAndSettle();
    expect(container.read(readerOwnsSystemUiProvider), isTrue);
    expect(overlays, [
      ['SystemUiOverlay.bottom'],
    ]);
    overlays.clear();

    router.pop();
    expect(container.read(readerOwnsSystemUiProvider), isFalse);
    await tester.pump();
    expect(find.byType(ReaderScreen, skipOffstage: false), findsOneWidget);
    expect(overlays, [
      ['SystemUiOverlay.bottom'],
    ]);

    await tester.pumpAndSettle();
    expect(find.byType(ReaderScreen), findsNothing);
    expect(overlays, hasLength(1));
  }, variant: _ios);

  testWidgets('Android reader pop restores edge-to-edge with the status bar', (
    tester,
  ) async {
    final (
      :router,
      :container,
      :overlays,
      :androidCalls,
      observer: _,
    ) = await _pumpReaderApp(
      tester,
      hideStatusBar: false,
      size: const Size(466, 678),
    );
    expect(androidCalls, isEmpty);

    router.push<void>('/reader/1');
    await tester.pumpAndSettle();
    expect(container.read(readerOwnsSystemUiProvider), isTrue);
    expect(androidCalls, [_immersive]);

    router.pop();
    await tester.pumpAndSettle();
    expect(container.read(readerOwnsSystemUiProvider), isFalse);
    expect(overlays, isEmpty);
    expect(androidCalls, [
      _immersive,
      _edgeToEdge,
      [
        'setStatusBarHidden',
        {'hidden': false},
      ],
    ]);
  });

  testWidgets('Android reader with fullscreen off shows a hidden status bar', (
    tester,
  ) async {
    final (
      :router,
      :androidCalls,
      container: _,
      overlays: _,
      observer: _,
    ) = await _pumpReaderApp(
      tester,
      hideStatusBar: true,
      readerFullscreen: false,
    );

    router.push<void>('/reader/1');
    await tester.pumpAndSettle();
    expect(androidCalls, [
      _edgeToEdge,
      [
        'setStatusBarHidden',
        {'hidden': true},
      ],
      _edgeToEdge,
      [
        'setStatusBarHidden',
        {'hidden': false},
      ],
    ]);
  });
}
