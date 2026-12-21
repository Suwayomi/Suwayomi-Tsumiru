// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/images/image_conversions.dart';

List<ServerConversion> _serverMap() => [
  ServerConversion(mimeType: 'default', target: 'image/png'),
  ServerConversion(
    mimeType: 'image/jpeg',
    target: 'image/webp',
    compressionLevel: 0.8,
  ),
  ServerConversion(
    mimeType: 'image/png',
    target: 'https://converter.example/process?quality=80&format=webp',
    callTimeout: 'PT30S',
    connectTimeout: 'PT10S',
    headers: [ServerConversionHeader(name: 'X-Token', value: 'abc')],
  ),
];

void main() {
  group('image processing conversions', () {
    test(
      'image conversion rules from the server show and save unchanged',
      () {
        final editor = editorConversionsFromServer(_serverMap());
        expect(editor, hasLength(3));

        // Without a default rule the editor prepends a blank one, exactly
        // like WebUI's maybeAddDefault.
        final prepended = editorConversionsFromServer(
          _serverMap().sublist(1),
        );
        expect(prepended.first.mimeType, 'default');
        expect(prepended.first.target, isEmpty);

        final rules = editor;
        expect(
          rules.map((r) => r.mode),
          [
            ImageConversionTargetMode.image,
            ImageConversionTargetMode.image,
            ImageConversionTargetMode.url,
          ],
        );
        expect(
          rules.map((r) => r.mimeType),
          ['default', 'jpeg', 'png'],
        );
        final url = rules.last;
        expect(url.compressionLevel, isNull);
        expect(
          url.searchParams.map((p) => (p.name, p.value)),
          [('quality', '80'), ('format', 'webp')],
        );

        final inputs = toServerConversionInputs(editor);
        expect(inputs, hasLength(3));
        final back = inputs
            .map(
              (i) => (
                mimeType: i.mimeType,
                target: i.target,
                compressionLevel: i.compressionLevel,
                callTimeout: i.callTimeout,
                connectTimeout: i.connectTimeout,
                headers: i.headers
                    ?.map((h) => (h.name, h.value))
                    .toList(),
              ),
            )
            .toList();
        expect(back[0].mimeType, 'default');
        expect(back[0].target, 'image/png');
        expect(back[1].mimeType, 'image/jpeg');
        expect(back[1].target, 'image/webp');
        expect(back[1].compressionLevel, 0.8);
        expect(back[2].mimeType, 'image/png');
        expect(
          back[2].target,
          'https://converter.example/process?quality=80&format=webp',
        );
        expect(back[2].callTimeout, 'PT30S');
        expect(back[2].connectTimeout, 'PT10S');
        expect(back[2].headers, [('X-Token', 'abc')]);
      },
    );

  });
}
