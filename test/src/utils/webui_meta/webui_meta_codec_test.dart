import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/utils/webui_meta/webui_meta_codec.dart';
import 'package:tsumiru/src/utils/webui_meta/webui_settings.dart';

Map<String, String> applyWrite(Map<String, String> existing, String? value) {
  final plan = planWebUiWrite(existing, 'notes', value);
  return {...existing, ...plan.set}
    ..removeWhere((key, _) => plan.delete.contains(key));
}

void main() {

  test('replacing a WebUI note leaves no leftover parts', () {
    final stale = {
      'webUI_notes': 'old',
      'webUI_notes_4': 'orphan',
      'webUI_notes_12': 'orphan',
      'webUI_notes_length': 'invalid',
      'webUI_notes_other': 'keep',
    };
    expect(applyWrite(stale, 'new'), {
      'webUI_notes': 'new',
      'webUI_notes_other': 'keep',
    });
    final long = applyWrite(stale, 'a' * 4001);
    expect(
      long.keys,
      unorderedEquals([
        'webUI_notes_0',
        'webUI_notes_1',
        'webUI_notes_length',
        'webUI_notes_other',
      ]),
    );
    expect(readWebUiValue(long, 'notes'), 'a' * 4001);
  });

  test('the page-gap setting is read from the WebUI value', () {
    expect(MangaMetaKeys.pageGap.key, 'webUI_pageGap');
    expect(MangaMeta.fromJson({'webUI_pageGap': '8'}).pageGap, 8);
    expect(decodeWebUiPageGap({'webUI_pageGap': '8'}), 8);
    expect(decodeWebUiPageGap({}), isNull);
  });

  test('a per-series page gap reads like the global one, and garbage clears it', () {
    expect(MangaMeta.fromJson({'webUI_pageGap': '8'}).pageGap, 8);
    expect(MangaMeta.fromJson({'webUI_pageGap': 'abc'}).pageGap, isNull);
  });


  test('clearing or shortening a WebUI note removes its leftover parts', () {
    final existing = applyWrite({}, 'a' * 8001);
    final plan = planWebUiWrite(existing, 'notes', 'short');
    expect(
      plan.delete,
      unorderedEquals([
      'webUI_notes_length',
      'webUI_notes_0',
      'webUI_notes_1',
      'webUI_notes_2',
      ]),
    );
    expect(applyWrite(existing, 'short'), {'webUI_notes': 'short'});
    final stale = {
      ...applyWrite({}, 'a' * 4001),
      'webUI_notes': 'old',
      'webUI_notes_4': 'orphan',
      'webUI_notes_other': 'keep',
      'webUI_other': 'keep',
    };
    expect(planWebUiWrite(stale, 'notes', null).set, isEmpty);
    expect(applyWrite(stale, null), {
      'webUI_notes_other': 'keep',
      'webUI_other': 'keep',
    });
  });
}
