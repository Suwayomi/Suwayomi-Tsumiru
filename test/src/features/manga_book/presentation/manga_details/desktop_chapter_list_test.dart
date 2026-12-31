// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter_batch/chapter_batch_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/chapter_list_entry.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/next_update_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/manga_details_screen.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/misc/toast/toast.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_top_bar.dart';

ChapterDto _chapter({
  required int id,
  bool read = false,
  bool bookmarked = false,
  bool downloaded = false,
  String? scanlator = 'Group A',
  int lastPageRead = 0,
  int pageCount = 20,
  String? realUrl,
}) => ChapterDto(
  chapterNumber: id.toDouble(),
  fetchedAt: '0',
  id: id,
  mangaId: 1,
  name: 'Chapter $id',
  pageCount: pageCount,
  realUrl: realUrl,
  scanlator: scanlator,
  sourceOrder: id,
  uploadDate: '0',
  url: '',
  meta: const [],
  user: Fragment$ChapterDto$user(
    isBookmarked: bookmarked,
    isDownloaded: downloaded,
    isRead: read,
    lastPageRead: lastPageRead,
    lastReadAt: read ? '1' : '0',
  ),
);

final _chapters = [
  _chapter(id: 1, read: true),
  // Current chapter: first unread, with reading progress.
  _chapter(id: 2, lastPageRead: 4, realUrl: 'https://example.com/c2'),
  // Downloaded + bookmarked + unknown scanlator.
  _chapter(
    id: 3,
    bookmarked: true,
    downloaded: true,
    scanlator: null,
    lastPageRead: 5,
    pageCount: 30,
    realUrl: 'https://example.com/c3',
  ),
  _chapter(id: 4),
  _chapter(id: 5),
  _chapter(id: 6),
];

final _manga = MangaDto.fromJson({
  '__typename': 'MangaType',
  'id': 1,
  'title': 'Test series',
  'author': 'An author',
  'user': {
    '__typename': 'MangaUserType',
    'bookmarkCount': 0,
    'downloadCount': 0,
    'inLibrary': true,
    'inLibraryAt': '0',
    'unreadCount': 5,
    // Reading progress, so the header offers Resume rather than Start.
    'lastReadChapter': {
      'id': 2,
      'user': {
        'isRead': false,
        'lastPageRead': 4,
        'lastReadAt': '1',
        '__typename': 'ChapterUserType',
      },
      '__typename': 'ChapterType',
    },
  },
  'chapters': {'totalCount': 6, '__typename': 'ChapterNodeList'},
  'genre': ['Action'],
  'initialized': true,
  'meta': [],
  'sourceId': '0',
  'status': 'ONGOING',
  'categories': {'nodes': [], '__typename': 'CategoryNodeList'},
  'trackRecords': {'nodes': [], '__typename': 'TrackRecordNodeList'},
  'updateStrategy': 'ALWAYS_UPDATE',
  'url': '',
});

class _Manga extends MangaWithId {
  @override
  Future<MangaDto?> build({required int mangaId}) async => _manga;
  @override
  Future<void> refresh([bool onlineFetch = false]) async {}
}

class _Chapters extends MangaChapterList {
  _Chapters(this.chapters);
  final List<ChapterDto> chapters;
  @override
  Future<List<ChapterDto>?> build({required int mangaId}) async => chapters;
  @override
  Future<void> refresh([bool onlineFetch = false]) async {}
}

class _RecordingBook extends MangaBookRepository {
  _RecordingBook()
    : super(
        GraphQLClient(
          link: HttpLink('http://localhost:0'),
          cache: GraphQLCache(),
        ),
      );

  /// Holds the answer to a bulk change.
  Completer<void>? gate;
  final batches = <ChapterBatch>[];
  final putCalls = <({int id, ChapterChange patch})>[];

  @override
  Future<void> modifyBulkChapters(ChapterBatch batch) async {
    batches.add(batch);
    await gate?.future;
  }

  @override
  Future<void> putChapter({
    required int chapterId,
    required ChapterChange patch,
  }) async => putCalls.add((id: chapterId, patch: patch));
}

class _Session extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async =>
      const AuthCredentialsState.empty();
}

class _FakeToast implements Toast {
  String? undoLabel;
  VoidCallback? undo;

  @override
  void showWithAction(
    String msg, {
    required String actionLabel,
    required VoidCallback onAction,
    Duration duration = const Duration(seconds: 5),
    BuildContext? overlayContext,
  }) {
    undoLabel = actionLabel;
    undo = onAction;
  }

  @override
  void show(
    String msg, {
    bool withMicrotask = false,
    bool instantShow = false,
  }) {}

  @override
  void showError(
    String error, {
    bool withMicrotask = false,
    bool instantShow = false,
  }) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Mirrors the desktop shell: the sidebar takes layout width from the page
/// (60 px collapsed, 208 px expanded) without changing the window size class.
class _ShellInset extends StatelessWidget {
  const _ShellInset({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final inset = width >= 1200 ? 208.0 : (width >= 840 ? 60.0 : 0.0);
    return Padding(
      padding: EdgeInsets.only(left: inset),
      child: child,
    );
  }
}

Widget _app(
  SharedPreferences preferences, {
  List<Override> overrides = const [],
  List<ChapterDto>? chapters,
}) {
  final list = chapters ?? _chapters;
  return ProviderScope(
    overrides: [
      ...overrides,
      sharedPreferencesProvider.overrideWithValue(preferences),
      offlineEnabledProvider.overrideWithValue(false),
      mangaWithIdProvider(mangaId: 1).overrideWith(_Manga.new),
      mangaChapterListProvider(mangaId: 1).overrideWith(() => _Chapters(list)),
      mangaChapterListWithFilterProvider(
        mangaId: 1,
      ).overrideWith((ref) => AsyncData(list)),
      mangaChapterListEntriesProvider(mangaId: 1).overrideWith(
        (ref) => AsyncData([for (final c in list) MangaChapterEntry(c)]),
      ),
      firstUnreadInFilteredChapterListProvider(
        mangaId: 1,
      ).overrideWith((ref) => list[list.length > 1 ? 1 : 0]),
      mangaNextUpdateProvider(mangaId: 1).overrideWith((ref) => null),
    ],
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // Native desktop draws the back button and title in the shell bar
      // above the page.
      home: Scaffold(
        body: Builder(
          builder: (context) => Column(
            children: [
              if (showsMergedTopBar(context)) const DesktopTopBar(),
              const Expanded(
                child: _ShellInset(child: MangaDetailsScreen(mangaId: 1)),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void _mockWindowManager() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('window_manager'), (
        call,
      ) async {
        if (call.method == 'isMaximized') return false;
        return null;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null),
  );
}

Future<void> _pumpDesktop(
  WidgetTester tester, {
  Size size = const Size(1400, 980),
  List<Override> overrides = const [],
  List<ChapterDto>? chapters,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  _mockWindowManager();
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    _app(preferences, overrides: overrides, chapters: chapters),
  );
  await tester.pumpAndSettle();
}

Future<void> _selectRange(WidgetTester tester, String from, String to) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.tap(find.text(from));
  await tester.tap(find.text(to));
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets("undoing a bulk mark-as-read restores each chapter's read state and progress", (
    tester,
  ) async {
    final book = _RecordingBook();
    final toast = _FakeToast();
    await _pumpDesktop(
      tester,
      overrides: [
        mangaBookRepositoryProvider.overrideWith((ref) => book),
        toastProvider.overrideWith((ref) => toast),
        authCredentialsStoreProvider.overrideWith(_Session.new),
      ],
    );
    await _selectRange(tester, 'Chapter 2', 'Chapter 4');
    expect(find.byType(Checkbox), findsWidgets);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('chapterSelectionHeader')),
        matching: find.byTooltip('Mark as read'),
      ),
    );
    await tester.pumpAndSettle();
    // The action cleared the selection, disposing the header whose ref the
    // Undo callback used to capture.
    expect(find.byType(Checkbox), findsNothing);
    expect(book.batches, hasLength(1));
    expect(toast.undo, isNotNull);

    toast.undo!();
    await tester.pumpAndSettle();

    final restored = {for (final c in book.putCalls) c.id: c.patch};
    expect(restored.keys, containsAll([2, 3, 4]));
    expect(restored[2]!.isRead, isFalse);
    expect(restored[2]!.lastPageRead, 4);
    expect(restored[3]!.isRead, isFalse);
    expect(restored[3]!.lastPageRead, 5);
    expect(restored[4]!.isRead, isFalse);
    expect(restored[4]!.lastPageRead, 0);
    // A restore, not another inverted bulk write.
    expect(book.batches, hasLength(1));
    expect(tester.takeException(), isNull);
  });

  group('leaving the series page', () {
    // Tall enough to show the chapters under the header.
    const phone = Size(400, 2400);
    const desktop = Size(1400, 980);
    late _RecordingBook book;
    late int libraryFetches;

    Future<void> open(WidgetTester tester, Size size) async {
      book = _RecordingBook();
      libraryFetches = 0;
      await _pumpDesktop(
        tester,
        size: size,
        overrides: [
          mangaBookRepositoryProvider.overrideWith((ref) => book),
          toastProvider.overrideWith((ref) => _FakeToast()),
          authCredentialsStoreProvider.overrideWith(_Session.new),
          // The series kept by the page never shows the change.
          libraryMangaListProvider.overrideWith((ref) async {
            libraryFetches++;
            return [_manga];
          }),
        ],
      );
      final library = ProviderScope.containerOf(
        tester.element(find.byType(MangaDetailsScreen)),
      ).listen(libraryMangaListProvider, (_, _) {});
      addTearDown(library.close);
      await tester.pumpAndSettle();
      expect(libraryFetches, 1);
    }

    Future<void> leave(WidgetTester tester) async {
      unawaited(
        Navigator.of(
          tester.element(find.byType(MangaDetailsScreen)),
        ).pushReplacement(
          MaterialPageRoute<void>(builder: (_) => const SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(MangaDetailsScreen), findsNothing);
    }

    for (final (name, size) in [('phone', phone), ('desktop', desktop)]) {
      testWidgets('$name: a plain visit keeps the library', (tester) async {
        await open(tester, size);
        await leave(tester);
        expect(libraryFetches, 1);
      });
    }

    testWidgets('phone: selected chapters marked read refetch it', (
      tester,
    ) async {
      await open(tester, phone);
      await tester.longPress(find.text('Chapter 4'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.done_all_rounded));
      await tester.pumpAndSettle();
      expect(book.batches, hasLength(1));
      expect(libraryFetches, 1, reason: 'only once the page is left');
      await leave(tester);
      expect(libraryFetches, 2);
    });

    testWidgets('desktop: selected chapters marked read refetch it', (
      tester,
    ) async {
      await open(tester, desktop);
      await _selectRange(tester, 'Chapter 2', 'Chapter 4');
      await tester.tap(find.byTooltip('Mark as read'));
      await tester.pumpAndSettle();
      expect(book.batches, hasLength(1));
      await leave(tester);
      expect(libraryFetches, 2);
    });

    testWidgets('a change saved after leaving refetches it then', (
      tester,
    ) async {
      await open(tester, phone);
      final saved = book.gate = Completer<void>();
      await tester.drag(find.text('Chapter 4'), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(book.batches, hasLength(1));
      await leave(tester);
      expect(libraryFetches, 1);
      saved.complete();
      await tester.pumpAndSettle();
      expect(libraryFetches, 2);
      expect(tester.takeException(), isNull);
    });
  });
}
