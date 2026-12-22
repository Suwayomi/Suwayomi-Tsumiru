import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumiru/src/features/about/data/app_update.dart';

void main() {
  test('an update zip that escapes its folder is rejected and leaves nothing behind', () async {
    final temp = await Directory.systemTemp.createTemp('tsumiru_win_update_');
    addTearDown(() => temp.delete(recursive: true));
    final install = await Directory(p.join(temp.path, 'install')).create();
    final zipFile = File(p.join(temp.path, 'bad.zip'));
    final archive = Archive()
      ..addFile(ArchiveFile.string('ok.txt', 'hello'))
      ..addFile(ArchiveFile.string('../evil', 'pwn'));
    final zipBytes = ZipEncoder().encode(archive);
    await zipFile.writeAsBytes(zipBytes);
    final digest = 'sha256:${sha256.convert(zipBytes)}';

    final staged = await stageWindowsUpdate(zipFile, install, digest);
    expect(staged, isNull);
    expect(
      Directory(p.join(install.path, '.tsumiru-update')).listSync(),
      isEmpty,
    );
  });

}
