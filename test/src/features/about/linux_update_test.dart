import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tsumiru/src/features/about/data/app_update.dart';

List<int> _elfPayload(String body) => [0x7F, 0x45, 0x4C, 0x46, ...body.codeUnits];

void main() {
  test('picks only the x86_64 AppImage asset and resolves a valid APPIMAGE target', () async {
    final digest = 'sha256:${'a' * 64}';
    final picked = pickLinuxAppImageAsset([
      {
        'name': 'tsumiru-v1.6.7-linux-x86_64.AppImage.zsync',
        'browser_download_url': 'https://example.com/app.AppImage.zsync',
        'size': 2048,
        'digest': digest,
      },
      {
        'name': 'tsumiru-v1.6.7-linux-x86_64.AppImage',
        'browser_download_url': 'https://example.com/app.AppImage',
        'size': 50 * 1024 * 1024,
        'digest': digest,
      },
    ]);
    expect(picked?.downloadUrl, 'https://example.com/app.AppImage');

    final temp = await Directory.systemTemp.createTemp('tsumiru_linux_upd_');
    addTearDown(() => temp.delete(recursive: true));
    final appDir = await Directory(p.join(temp.path, 'mount')).create();
    final execInMount = await File(
      p.join(appDir.path, 'usr', 'bin', 'tsumiru'),
    ).create(recursive: true);
    final outsideExec = await File(
      p.join(temp.path, 'other', 'tsumiru'),
    ).create(recursive: true);
    final real = await File(
      p.join(temp.path, 'tsumiru.AppImage'),
    ).writeAsBytes(_elfPayload('v1'));
    final link = await Link(
      p.join(temp.path, 'app-link.AppImage'),
    ).create(real.path);

    expect(
      (await linuxAppImageFile(
        environment: {'APPIMAGE': link.path, 'APPDIR': appDir.path},
        resolvedExecutable: execInMount.path,
      ))?.path,
      await real.resolveSymbolicLinks(),
    );
    expect(
      await linuxAppImageFile(
        environment: {'APPIMAGE': real.path, 'APPDIR': appDir.path},
        resolvedExecutable: outsideExec.path,
      ),
      isNull,
    );
    expect(
      await linuxAppImageFile(
        environment: {
          'APPIMAGE': real.path,
          'APPDIR': appDir.path,
          'FLATPAK_ID': 'io.github.aaronbamblett.tsumiru',
        },
        resolvedExecutable: execInMount.path,
      ),
      isNull,
    );
    expect(
      await linuxAppImageFile(
        environment: {'APPIMAGE': 'relative.AppImage', 'APPDIR': appDir.path},
        resolvedExecutable: execInMount.path,
      ),
      isNull,
    );
  });

  test('replaces an AppImage with verified ELF bytes and rejects bad inputs', () async {
    final temp = await Directory.systemTemp.createTemp('tsumiru_linux_upd_');
    addTearDown(() => temp.delete(recursive: true));
    final target = File(p.join(temp.path, 'tsumiru.AppImage'));
    await target.writeAsBytes(_elfPayload('old-version'));
    await Process.run('chmod', ['700', target.path]);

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
    expect((await target.stat()).mode & 0x1FF, 0x1C0);
    expect(
      temp.listSync().where((e) => p.basename(e.path).startsWith('.tsumiru-update-')),
      isEmpty,
    );
  });

  test('scrubs AppImage mount env vars and relaunches after the old process exits', () async {
    final cleaned = linuxAppImageRelaunchEnvironment({
      'APPIMAGE': '/home/u/tsumiru.AppImage',
      'APPDIR': '/tmp/.mount_tsumiruXYZ',
      'ARGV0': './tsumiru.AppImage',
      'OWD': '/home/u',
      'LD_LIBRARY_PATH': '/tmp/.mount_tsumiruXYZ/usr/lib:/usr/local/lib',
      'PATH': '/tmp/.mount_tsumiruXYZ/usr/bin:/usr/bin',
      'GDK_PIXBUF_MODULE_FILE': '/tmp/.mount_tsumiruXYZ/usr/lib/loaders.cache',
      'QT_PLUGIN_PATH': '/tmp/.mount_tsumiruXYZ/usr/plugins',
      'DISPLAY': ':0',
      'WAYLAND_DISPLAY': 'wayland-0',
    });
    expect(cleaned.containsKey('APPIMAGE'), isFalse);
    expect(cleaned.containsKey('APPDIR'), isFalse);
    expect(cleaned.containsKey('ARGV0'), isFalse);
    expect(cleaned.containsKey('OWD'), isFalse);
    expect(cleaned.containsKey('GDK_PIXBUF_MODULE_FILE'), isFalse);
    expect(cleaned.containsKey('QT_PLUGIN_PATH'), isFalse);
    expect(cleaned['LD_LIBRARY_PATH'], '/usr/local/lib');
    expect(cleaned['PATH'], '/usr/bin');
    expect(cleaned['DISPLAY'], ':0');
    expect(cleaned['WAYLAND_DISPLAY'], 'wayland-0');

    final temp = await Directory.systemTemp.createTemp('tsumiru_linux_relaunch_');
    addTearDown(() => temp.delete(recursive: true));
    final marker = File(p.join(temp.path, 'ran.txt'));
    final fakeApp = File(p.join(temp.path, 'fake.AppImage'));
    await fakeApp.writeAsString(
      '#!/bin/sh\nprintf "%s|%s" "\$APPDIR" "\$KEEP_ME" > "${marker.path}"\n',
    );
    await Process.run('chmod', ['755', fakeApp.path]);

    final sleeper = await Process.start('/bin/sh', ['-c', 'sleep 0.2']);
    await launchLinuxAppImageAfterExit(
      fakeApp,
      waitPid: sleeper.pid,
      environment: {
        'PATH': Platform.environment['PATH'] ?? '/usr/bin:/bin',
        'APPDIR': '/tmp/.mount_old',
        'KEEP_ME': 'ok',
      },
    );
    await sleeper.exitCode;

    for (var i = 0; i < 100 && !await marker.exists(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(await marker.exists(), isTrue);
    expect(await marker.readAsString(), '|ok');
  });
}
