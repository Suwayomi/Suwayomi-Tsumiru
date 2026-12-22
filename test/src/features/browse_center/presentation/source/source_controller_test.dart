// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/browse_center/domain/source/source_model.dart';

SourceDto _src({
  required String id,
  required String name,
  String lang = 'en',
  bool pinned = false,
  bool hidden = false,
}) => SourceDto.fromJson({
  'displayName': name,
  'iconUrl': '',
  'id': id,
  'isConfigurable': false,
  'contentWarning': 'SAFE',
  'lang': lang,
  'name': name,
  'supportsLatest': true,
  '__typename': 'SourceType',
  'meta': [
    if (pinned)
      {
        'key': 'webUI_isPinned',
        'value': 'true',
        '__typename': 'SourceMetaType',
      },
    if (hidden)
      {
        'key': 'tsumiru_isHidden',
        'value': 'true',
        '__typename': 'SourceMetaType',
      },
  ],
  'extension': {
    'pkgName': 'pkg',
    'repo': 'repo',
    'isObsolete': false,
    '__typename': 'ExtensionType',
  },
});

void main() {
  final mangaDex = _src(id: '1', name: 'MangaDex');
  final asura = _src(id: '3', name: 'Asura Scans', pinned: true);

  test('pinned and hidden meta parse only when the value is "true"', () {
    expect(asura.isPinned, isTrue);
    expect(mangaDex.isPinned, isFalse);
    expect(_src(id: '9', name: 'x').isPinned, isFalse);

    expect(_src(id: '9', name: 'x', hidden: true).isHidden, isTrue);
    expect(mangaDex.isHidden, isFalse);
    // a pinned-but-not-hidden source is not hidden
    expect(asura.isHidden, isFalse);
  });

}
