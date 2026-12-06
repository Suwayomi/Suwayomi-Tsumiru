// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/offline/data/background/download_task_handler.dart';

void main() {
  Map<String, Object> add(int chapterId, int generation) => {
    'op': 'add',
    'chapterId': chapterId,
    'mangaId': 1,
    'gen': generation,
  };

  test('a merge does not queue again a chapter this run finished', () {
    // The app still lists a finished chapter as pending until it publishes
    // it, so a merge in that window used to download it a second time.
    final handler = DownloadTaskHandler()..markDownloadedForTest(5, 2);
    handler.onReceiveData(add(5, 2));
    expect(handler.queueForTest, isEmpty);
  });

  test('a chapter deleted and requested again downloads again', () {
    // A delete bumps the generation, so the new request is new work.
    final handler = DownloadTaskHandler()..markDownloadedForTest(5, 2);
    handler.onReceiveData(add(5, 3));
    expect(handler.queueForTest, {5});
  });

  test('a new chapter merges as before', () {
    final handler = DownloadTaskHandler()..onReceiveData(add(6, 0));
    expect(handler.queueForTest, {6});
  });
}
