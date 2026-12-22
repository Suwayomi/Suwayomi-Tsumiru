import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/widgets/manga_cover/widgets/manga_badges.dart';

String _millis(int year, int month, int day) =>
    DateTime(year, month, day).millisecondsSinceEpoch.toString();

int? _age({
  required String? uploadDate,
  required int threshold,
  required DateTime now,
  Enum$MangaStatus status = Enum$MangaStatus.ONGOING,
}) => noNewChaptersAgeMonths(
  status: status,
  uploadDateMillis: uploadDate,
  isLocal: false,
  thresholdMonths: threshold,
  now: now,
);

void main() {
  test('threshold boundary counts whole months with month-end clamping', () {
    expect(
      _age(
        uploadDate: _millis(2026, 9, 3),
        threshold: 3,
        now: DateTime(2026, 12, 3),
      ),
      3,
    );
    expect(
      _age(
        uploadDate: _millis(2026, 9, 4),
        threshold: 3,
        now: DateTime(2026, 12, 3),
      ),
      isNull,
    );
    expect(
      _age(
        uploadDate: _millis(2026, 9, 3),
        threshold: 3,
        now: DateTime(2026, 12, 2),
      ),
      isNull,
    );
    expect(
      _age(
        uploadDate: _millis(2026, 8, 31),
        threshold: 3,
        now: DateTime(2026, 11, 30),
      ),
      3,
    );
    expect(
      _age(
        uploadDate: _millis(2026, 1, 31),
        threshold: 1,
        now: DateTime(2026, 2, 28),
      ),
      1,
    );
    expect(
      _age(
        uploadDate: _millis(2024, 1, 1),
        threshold: 3,
        now: DateTime(2026, 12, 3),
        status: Enum$MangaStatus.COMPLETED,
      ),
      isNull,
    );
    expect(
      _age(uploadDate: null, threshold: 3, now: DateTime(2026, 12, 3)),
      isNull,
    );
  });
}
