import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:tsumiru/src/features/history/data/history_repository.dart';

class _Server extends Link {
  _Server([this.chapters = const []]);

  final List<Map<String, dynamic>> chapters;
  Map<String, dynamic>? variables;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    variables = request.variables;
    yield Response(
      response: const {},
      data: {
        '__typename': 'Query',
        'chapters': {'__typename': 'ChapterNodeList', 'nodes': chapters},
      },
    );
  }
}

HistoryRepository _repository(_Server server) =>
    HistoryRepository(GraphQLClient(link: server, cache: GraphQLCache()));

Map<String, dynamic> _chapter(
  int id, {
  required int manga,
  required int readAt,
  bool isRead = true,
}) => {
  '__typename': 'ChapterType',
  'id': id,
  'mangaId': manga,
  'sourceOrder': id,
  'chapterNumber': 1.0,
  'fetchedAt': '0',
  'uploadDate': '0',
  'name': 'Chapter $id',
  'pageCount': 10,
  'realUrl': null,
  'scanlator': null,
  'url': '/$id',
  'meta': <Object>[],
  'user': {
    '__typename': 'ChapterUserType',
    'isBookmarked': false,
    'isDownloaded': false,
    'isRead': isRead,
    'lastPageRead': 0,
    'lastReadAt': '$readAt',
  },
  'manga': {
    '__typename': 'MangaType',
    'id': manga,
    'title': 'Series $manga',
    'thumbnailUrl': null,
    'thumbnailUrlLastFetched': null,
    'author': null,
    'meta': <Object>[],
    'user': {
      '__typename': 'MangaUserType',
      'inLibrary': true,
      'unreadCount': 0,
    },
  },
};

void main() {
  test('only chapters with a read date are asked for', () async {
    final server = _Server();

    await _repository(server).getReadingHistory(inLibrary: true);

    final filter = server.variables!['filter'] as Map<String, dynamic>;
    expect(filter['lastReadAt'], {'isNull': false, 'greaterThan': '0'});
    expect(filter['inLibrary'], {'equalTo': true});
    // The server adds a top-level `or` to the other conditions as an
    // alternative, which would make the date optional
    expect(filter['or'], isNull);
    expect(filter['and'], [
      {
        'or': [
          {
            'isRead': {'equalTo': true},
          },
          {
            'lastPageRead': {'greaterThan': 0},
          },
        ],
      },
    ]);
    // Another column would keep the server from reading them off its index
    expect(server.variables!['order'], [
      {'by': 'LAST_READ_AT', 'byType': 'DESC'},
    ]);
  });

  test('a series shows its latest read chapter, the furthest at the same '
      'date', () async {
    final server = _Server([
      _chapter(9, manga: 2, readAt: 400, isRead: false),
      _chapter(3, manga: 1, readAt: 300),
      _chapter(5, manga: 1, readAt: 300),
      _chapter(4, manga: 1, readAt: 300),
      _chapter(8, manga: 2, readAt: 200),
      _chapter(7, manga: 1, readAt: 100),
    ]);

    final items = await _repository(server).getReadingHistory();

    expect([for (final item in items) item.id], [5, 8]);
  });
}
