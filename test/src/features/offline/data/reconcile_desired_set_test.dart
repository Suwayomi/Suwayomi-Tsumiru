import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/reconcile_logic.dart';

OfflineChapter ch(
  int id,
  int idx, {
  bool read = false,
  bool pinned = false,
  OfflineDeviceState deviceState = OfflineDeviceState.none,
  double? chapterNumber,
  String? uploadDate,
  String? fetchedAt,
  String? name,
}) => OfflineChapter(
  id: id,
  mangaId: 1,
  name: name ?? 'c$id',
  chapterIndex: idx,
  isRead: read,
  lastPageRead: 0,
  isBookmarked: false,
  serverIsDownloaded: true,
  deviceState: deviceState,
  pageCount: 1,
  bytes: 0,
  pinned: pinned,
  downloadedAt: null,
  progressDirty: false,
  bookmarkDirty: false,
  readStateDirty: false,
  readStateManual: false,
  syncedIsRead: false,
  updatedAt: DateTime(2026),
  downloadGeneration: 0,
  serverFetchAttempts: 0,
  chapterNumber: chapterNumber,
  uploadDate: uploadDate,
  fetchedAt: fetchedAt,
);

void main() {
  final chapters = [
    ch(1, 1, read: true),
    ch(2, 2, read: true),
    ch(3, 3), // unread
    ch(4, 4), // unread
    ch(5, 5), // unread
  ];

  test('each keep rule keeps the chapters it promises', () {
    expect(desiredChapterIds(chapters, OfflineKeepRule.off, 3), isEmpty);
    final withPin = [...chapters, ch(9, 9, read: true, pinned: true)];
    expect(desiredChapterIds(withPin, OfflineKeepRule.off, 3), {9});

    expect(desiredChapterIds(chapters, OfflineKeepRule.all, 3), {
      1,
      2,
      3,
      4,
      5,
    });

    expect(desiredChapterIds(chapters, OfflineKeepRule.allUnread, 3), {
      3,
      4,
      5,
    });

    expect(desiredChapterIds(chapters, OfflineKeepRule.nUnread, 2), {3, 4});

    // Pinned chapters are unioned even when read or beyond N.
    final pinned = [...chapters, ch(1, 1, read: true, pinned: true)];
    expect(desiredChapterIds(pinned, OfflineKeepRule.nUnread, 2), {1, 3, 4});
  });

  group('retainedChapterIds (what may STAY on device)', () {
    test(
      'marking a far-ahead chapter read keeps earlier unread downloads',
      () {
        // At ch.100 (read); 11..13 already downloaded but unread and behind the
        // furthest-read floor. The download set only wants the next unread
        // ahead of the floor, but retention must keep 11..13 so reconcile does
        // not evict chapters the reader already has.
        final c = [
          ch(11, 11, deviceState: OfflineDeviceState.downloaded),
          ch(12, 12, deviceState: OfflineDeviceState.downloaded),
          ch(13, 13, deviceState: OfflineDeviceState.downloaded),
          ch(100, 100, read: true),
          ch(101, 101), // unread, ahead
        ];
        expect(desiredChapterIds(c, OfflineKeepRule.nUnread, 2), {101});
        expect(retainedChapterIds(c, OfflineKeepRule.nUnread, 2), {
          11,
          12,
          13,
          101,
        });
      },
    );
  });

  group('sortAxis — the keep-window follows a manga\'s OWN chapter sort, not '
      'a single app-wide order', () {
    test('the keep window follows upload date order when sorted by upload', () {
      // Chapter 40 has an earlier chapterIndex/chapterNumber than 30, but was
      // uploaded LATER (e.g. a re-scan or a delayed batch). Under
      // sortAxis.uploadedAt the window must follow upload order, not index.
      final c = [
        ch(10, 1, read: true, chapterNumber: 1.0, uploadDate: '1000'),
        ch(30, 2, chapterNumber: 2.0, uploadDate: '3000'), // uploaded later
        ch(40, 3, chapterNumber: 3.0, uploadDate: '2000'), // uploaded earlier
      ];
      expect(
        desiredChapterIds(
          c,
          OfflineKeepRule.nUnread,
          1,
          sortAxis: ChapterSortAxis.uploadedAt,
        ),
        {40},
        reason: 'uploadDate 2000 (chapter 40) precedes 3000 (chapter 30)',
      );
    });
  });
}
