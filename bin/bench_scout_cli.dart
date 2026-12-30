import 'dart:io';

import 'package:bench_scout/cli/bench_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = BenchScoutCliRunner();
  runner.installSignalHandlers();
  try {
    exitCode = await runner.run(args);
  } finally {
    await runner.disposeSignalHandlers();
  }
}
