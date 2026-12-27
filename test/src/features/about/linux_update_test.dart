import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumiru/src/features/about/data/app_update.dart';

List<int> _elfPayload(String body) => [0x7F, 0x45, 0x4C, 0x46, ...body.codeUnits];

void main() {

  test('replaces an AppImage with verified ELF bytes and rejects bad inputs', () async {
    final temp = await Directory.systemTemp.createTemp('tsumiru_linux_upd_');
    addTearDown(() => temp.delete(recursive: true));
    final target = File(p.join(temp.path, 'tsumiru.AppImage'));
    await target.writeAsBytes(_elfPayload('old-version'));
    // Windows has no POSIX permission bits: the mode checks run on Linux and macOS only.
    final posix = !Platform.isWindows;
    if (posix) await Process.run('chmod', ['700', target.path]);

    final badElf = File(p.join(temp.path, 'not-elf.AppImage'));
    await badElf.writeAsString('<html>error</html>');
    final badDigest = 'sha256:${sha256.convert(await badElf.readAsBytes())}';
    expect(await installLinuxAppImageUpdate(badElf, target, badDigest), isFalse);
    expect(await target.readAsBytes(), _elfPayload('old-version'));

    final goodBytes = _elfPayload('new-version');
    final good = File(p.join(temp.path, 'good.AppImage'));
    await good.writeAsBytes(goodBytes);
    final wrongDigest = 'sha256:${'0' * 64}';
    expect(await installLinuxAppImageUpdate(good, target, wrongDigest), isFalse);
    expect(await target.readAsBytes(), _elfPayload('old-version'));

    final goodDigest = 'sha256:${sha256.convert(goodBytes)}';
    expect(await installLinuxAppImageUpdate(good, target, goodDigest), isTrue);
    expect(await target.readAsBytes(), goodBytes);
    if (posix) expect((await target.stat()).mode & 0x1FF, 0x1C0);
    expect(
      temp.listSync().where((e) => p.basename(e.path).startsWith('.tsumiru-update-')),
      isEmpty,
    );
  });

}
