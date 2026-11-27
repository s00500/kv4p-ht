// Build hook: compiles the vendored Codec2 sources (third_party/codec2) into a dynamic library for the
// target platform. Flutter runs it for app builds (iOS: an embedded framework) and for `flutter test`
// (a host dylib), so the unit tests exercise the same C code as the app.
import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const _codec2Dir = 'third_party/codec2/src';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final srcDir = Directory.fromUri(input.packageRoot.resolve('$_codec2Dir/'));
    final sources = srcDir
        .listSync()
        .whereType<File>()
        .map((f) => f.uri.pathSegments.last)
        .where((name) => name.endsWith('.c'))
        .map((name) => '$_codec2Dir/$name')
        .toList()
      ..sort();

    final os = input.config.code.targetOS;
    final builder = CBuilder.library(
      name: 'codec2',
      // Asset id package:codec2_ffi/src/codec2_bindings.dart, used by the @Native bindings.
      assetName: 'src/codec2_bindings.dart',
      sources: sources,
      includes: [_codec2Dir],
      libraries: (os == OS.linux || os == OS.android) ? const ['m'] : const [],
      // -O2 as in the codec2 reference build the bit-exactness test compares against. No fast-math: it
      // would change the float results and with them the bitstream.
      optimizationLevel: OptimizationLevel.o2,
      // Vendored upstream code: keep the app's build log free of its warnings.
      flags: const ['-w'],
    );
    await builder.run(
      input: input,
      output: output,
      logger: Logger.detached('codec2_ffi')
        ..level = Level.WARNING
        ..onRecord.listen((record) => stderr.writeln(record.message)),
    );
  });
}
