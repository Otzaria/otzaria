// ignore_for_file: avoid_print
// CI only (signing_install_macos.yml): applies a macOS/Linux differential update package to a copy
// of the old install, with the very code the release uses to verify its own packages
// (applyTreeUpdatePackage), so the workflow can then run codesign on the PATCHED app.
//
//   dart tool/signing/tests/apply_tree_package.dart --package <zip> --root <old.app copy>
//       --platform macos --architecture universal
import 'dart:io';

import '../../release/generate_update_package.dart' show applyTreeUpdatePackage;

String _option(List<String> args, String name) {
  final index = args.indexOf('--$name');
  if (index < 0 || index + 1 >= args.length) {
    stderr.writeln('missing --$name');
    exit(2);
  }
  return args[index + 1];
}

Future<void> main(List<String> args) async {
  final package = File(_option(args, 'package'));
  final root = Directory(_option(args, 'root'));
  if (!package.existsSync() || !root.existsSync()) {
    stderr.writeln('package or root does not exist');
    exit(2);
  }
  await applyTreeUpdatePackage(
    package: package,
    root: root,
    platform: _option(args, 'platform'),
    architecture: _option(args, 'architecture'),
  );
  print('applied ${package.path} to ${root.path}');
}
