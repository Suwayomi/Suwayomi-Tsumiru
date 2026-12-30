// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../quick_open/presentation/unified_search/unified_search_providers.dart';
import '../../../domain/manga/manga_model.dart';

void openSeriesFilterSearch(
  BuildContext context,
  WidgetRef ref,
  MangaDto manga, {
  required String key,
  required String value,
}) {
  final name = value.replaceAll('"', '');
  final sourceName = manga.source?.displayName ?? manga.source?.name;
  openUnifiedSearch(
    context,
    ref,
    query: '$key:"$name"',
    source: sourceName == null
        ? null
        : (id: manga.sourceId, name: sourceName),
    plainName: name,
  );
}

void copySeriesText(BuildContext context, WidgetRef ref, String text) {
  Clipboard.setData(ClipboardData(text: text));
  ref.read(toastProvider)?.show(context.l10n.copiedToClipboard);
}
