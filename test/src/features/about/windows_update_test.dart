import 'dart:convert';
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

  test('an update zip is unpacked into the staging folder', () async {
    final temp = await Directory.systemTemp.createTemp('tsumiru_win_update_');
    addTearDown(() => temp.delete(recursive: true));
    final install = await Directory(p.join(temp.path, 'install')).create();
    final zipFile = File(p.join(temp.path, 'good.zip'));
    final archive = Archive()
      ..addFile(ArchiveFile.string('tsumiru.exe', 'binary-payload'))
      ..addFile(ArchiveFile.string('data/app.so', 'asset-payload'));
    final zipBytes = ZipEncoder().encode(archive);
    await zipFile.writeAsBytes(zipBytes);
    final digest = 'sha256:${sha256.convert(zipBytes)}';

    final staged = await stageWindowsUpdate(zipFile, install, digest);
    final expectedDir = p.join(install.path, '.tsumiru-update', 'new');
    expect(staged, isNotNull);
    expect(staged!.path, expectedDir);
    expect(
      await File(p.join(expectedDir, 'tsumiru.exe')).readAsString(),
      'binary-payload',
    );
    expect(
      await File(p.join(expectedDir, 'data', 'app.so')).readAsString(),
      'asset-payload',
    );
    final manifestLines = (await File(
      p.join(expectedDir, 'manifest.txt'),
    ).readAsString())
        .trimRight()
        .split('\n');
    final exeHash = sha256.convert(utf8.encode('binary-payload'));
    final assetHash = sha256.convert(utf8.encode('asset-payload'));
    expect(manifestLines, [
      '$exeHash ${'binary-payload'.length} tsumiru.exe',
      '$assetHash ${'asset-payload'.length} data\\app.so',
      'end 2',
    ]);
  });
}
