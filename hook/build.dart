import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const _assetName = 'tsumiru_pages';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    switch (input.config.code.targetOS) {
      case OS.linux:
        output.assets.code.add(
          CodeAsset(
            package: input.packageName,
            name: _assetName,
            linkMode: DynamicLoadingSystem(Uri.file('libtsumiru_avif.so')),
          ),
        );
      case OS.macOS || OS.iOS:
        final library = CBuilder.library(
          name: _assetName,
          packageName: input.packageName,
          assetName: _assetName,
          sources: [
            input.packageRoot.resolve('native/page_core.cc').toFilePath(),
            input.packageRoot
                .resolve('native/page_decode_apple.cc')
                .toFilePath(),
          ],
          language: Language.cpp,
          std: 'c++17',
          frameworks: ['ImageIO', 'CoreGraphics', 'CoreFoundation'],
        );
        await library.run(input: input, output: output);
      case OS.windows:
        output.assets.code.add(
          CodeAsset(
            package: input.packageName,
            name: _assetName,
            linkMode: DynamicLoadingSystem(Uri.file('tsumiru_image.dll')),
          ),
        );
    }
  });
}
