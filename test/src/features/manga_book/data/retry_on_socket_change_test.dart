// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// The queries of the updates and downloads repositories run again on a socket
// change if they failed, and only then.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:tsumiru/src/features/manga_book/data/downloads/downloads_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads_queue/downloads_queue_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/update_status/update_status_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

import '../../../../helpers/legacy_account_access.dart';

GraphQLClient _client() => GraphQLClient(
  link: Link.function((request, [forward]) => const Stream.empty()),
  cache: GraphQLCache(),
);

/// Counts the queries, and fails them while the server is out of reach.
class _Server {
  bool reachable = true;
  int queries = 0;
  Completer<void>? gate;

  Future<T> answer<T>(T value) async {
    queries++;
    final reached = reachable;
    await gate?.future;
    if (!reached) throw const SocketException('offline');
    return value;
  }
}

class _Updates extends UpdatesRepository {
  _Updates(this.server) : super(_client(), _client);
  final _Server server;

  @override
  Future<UpdateProgressDto?> updateProgress() => server.answer(null);
  @override
  Future<String?> lastUpdateTimestamp() => server.answer('1');
  @override
  Future<List<MangaDto>> failedUpdates() => server.answer(const []);
  @override
  Future<int?> failedUpdateCount() => server.answer(2);
  @override
  Stream<UpdateProgressDto?> updateProgressSubscription() =>
      const Stream.empty();
}

class _Downloads extends DownloadsRepository {
  _Downloads(this.server)
    : super(_client(), _client, permissions: legacyAccountPermissions);
  final _Server server;

  @override
  Future<DownloadStatusDto?> getDownloadStatus() => server.answer(null);
}

void main() {
  final queries = <String, ProviderListenable<AsyncValue<Object?>>>{
    'the download queue': downloadStatusProvider,
    'the update progress': updateProgressSummaryProvider,
    'the last update': libraryLastUpdatedProvider,
    'the failed updates': failedUpdatesProvider,
    'the failed update count': failedUpdateCountProvider,
  };

  for (final MapEntry(key: name, value: provider) in queries.entries) {
    group(name, () {
      late _Server server;
      late ProviderContainer container;

      Future<void> changeSocket() {
        container.invalidate(graphQlSubscriptionClientProvider);
        return pumpEventQueue();
      }

      Future<void> open({required bool reachable, Completer<void>? gate}) {
        server = _Server()
          ..reachable = reachable
          ..gate = gate;
        container = ProviderContainer(
          retry: (_, _) => null,
          overrides: [
            graphQlSubscriptionClientProvider.overrideWith((ref) => _client()),
            updatesRepositoryProvider.overrideWithValue(_Updates(server)),
            downloadsRepositoryProvider.overrideWithValue(_Downloads(server)),
          ],
        );
        addTearDown(container.dispose);
        container.listen(provider, (_, _) {}, onError: (_, _) {});
        return pumpEventQueue();
      }

      test('runs again after failing, until it succeeds', () async {
        await open(reachable: false);
        expect(container.read(provider).hasError, isTrue);
        expect(server.queries, 1);

        await changeSocket();
        expect(server.queries, 2);
        expect(container.read(provider).hasError, isTrue);

        server.reachable = true;
        await changeSocket();
        expect(server.queries, 3);
        expect(container.read(provider).hasError, isFalse);

        await changeSocket();
        expect(server.queries, 3, reason: 'it succeeded');
      });

      test('is not repeated when it succeeded', () async {
        await open(reachable: true);
        await changeSocket();
        expect(server.queries, 1);
      });

      test('runs again when it fails after the change', () async {
        final gate = Completer<void>();
        await open(reachable: false, gate: gate);
        server.reachable = true;
        await changeSocket();
        expect(server.queries, 1, reason: 'it may still succeed');

        gate.complete();
        await pumpEventQueue();
        expect(server.queries, 2);
        expect(container.read(provider).hasError, isFalse);
      });
    });
  }
}
