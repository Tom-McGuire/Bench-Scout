import 'dart:async';

import 'package:network_suite_shared/network_suite_shared_core.dart';

import '../data/services/database/benchmark_database_service.dart';
import '../data/services/iperf/iperf_binary_service.dart';
import '../data/services/iperf/iperf_client_service.dart';
import '../data/services/iperf/iperf_server_service.dart';
import '../data/services/network/network_interface_service.dart';
import '../data/services/ping/bufferbloat_ping_service.dart';
import '../domain/models/benchmark_config.dart';
import '../domain/models/benchmark_result.dart';
import '../domain/models/network_validator.dart';

/// Canonical Bench Scout version constant shared across CLI and Control Server.
const String benchScoutVersion = '0.7.0+1';

/// Canonical Bench Scout application identifier.
const String benchScoutAppId = 'bench-scout';

/// Factory for creating a [SuiteControlClient] targeting a running Bench Scout
/// GUI or `serve` daemon.
typedef BenchControlClientFactory = SuiteControlClient Function({
  required String host,
  int? port,
  String? token,
  required Duration timeout,
});

/// Pure-Dart CLI runner for **Bench Scout** (`bench_scout_cli`), exposing
/// headless TCP/UDP `iperf3` benchmarks, bufferbloat latency testing,
/// `server start|stop`, headless `serve` daemon mode with [SuiteControlServer]
/// on port `44110`, SQLite history queries, adapter discovery, and `gui`
/// control commands.
class BenchScoutCliRunner extends SuiteCliRunner {
  BenchScoutCliRunner({
    super.outSink,
    super.errSink,
    super.hasTerminal,
    super.environment,
    IPerfBinaryService Function({String? customPath})? binaryServiceFactory,
    IPerfClientService Function()? clientServiceFactory,
    IPerfServerService Function()? serverServiceFactory,
    BufferbloatPingService Function()? pingServiceFactory,
    BenchmarkDatabaseService Function()? dbServiceFactory,
    NetworkInterfaceService? networkInterfaceService,
    this.controlClientFactory,
  }) : _shutdownHook = _ShutdownHook(),
       _binaryServiceFactory =
           binaryServiceFactory ??
           (({String? customPath}) =>
               IPerfBinaryService(customPath: customPath)),
       _clientServiceFactory =
           clientServiceFactory ?? (() => IPerfClientService()),
       _serverServiceFactory =
           serverServiceFactory ?? (() => IPerfServerService()),
       _pingServiceFactory =
           pingServiceFactory ?? (() => BufferbloatPingService()),
       _dbServiceFactory =
           dbServiceFactory ?? (() => BenchmarkDatabaseService()),
       _networkInterfaceService =
           networkInterfaceService ?? NetworkInterfaceService(),
       super(
         appId: benchScoutAppId,
         appName: 'Bench Scout',
         version: benchScoutVersion,
         executableName: 'bench_scout_cli',
         description:
             'Bench Scout pure-Dart CLI worker — TCP/UDP iPerf3 benchmarking, '
             'bufferbloat testing, headless serve daemon, and run history.',
         defaultControlPort: SuiteControlPorts.benchScout,
         supportedModes: const ['headless', 'serve', 'connect'],
         onShutdown: null,
       ) {
    addCommand(_RunCommand());
    addCommand(_ServerCommand(_shutdownHook));
    addCommand(_ServeCommand(_shutdownHook));
    addCommand(_HistoryCommand());
    addCommand(_AdaptersCommand());
    addCommand(_GuiCommand());
  }

  final _ShutdownHook _shutdownHook;
  final IPerfBinaryService Function({String? customPath}) _binaryServiceFactory;
  final IPerfClientService Function() _clientServiceFactory;
  final IPerfServerService Function() _serverServiceFactory;
  final BufferbloatPingService Function() _pingServiceFactory;
  final BenchmarkDatabaseService Function() _dbServiceFactory;
  final NetworkInterfaceService _networkInterfaceService;
  final BenchControlClientFactory? controlClientFactory;

  @override
  Future<void> Function()? get onShutdown => _shutdownHook.trigger;

  /// Triggers any active long-running command (`server start` / `serve`) to
  /// stop gracefully. Exposed for tests and OS signal handling.
  Future<void> requestGracefulShutdown() => _shutdownHook.trigger();

  IPerfBinaryService createBinaryService({String? customPath}) =>
      _binaryServiceFactory(customPath: customPath);

  IPerfClientService createClientService() => _clientServiceFactory();

  IPerfServerService createServerService() => _serverServiceFactory();

  BufferbloatPingService createPingService() => _pingServiceFactory();

  BenchmarkDatabaseService createDatabaseService() => _dbServiceFactory();

  NetworkInterfaceService get networkInterfaceService =>
      _networkInterfaceService;

  SuiteControlClient resolveControlClient({Duration? timeoutOverride}) {
    final timeout = timeoutOverride ?? timeoutDuration ?? const Duration(seconds: 5);
    final factory = controlClientFactory;
    if (factory != null) {
      return factory(
        host: controlHost,
        port: controlPortOption,
        token: controlToken,
        timeout: timeout,
      );
    }
    return SuiteControlClient.resolve(
      appIdOrAlias: benchScoutAppId,
      hostOverride: controlHost,
      portOverride: controlPortOption,
      tokenOverride: controlToken,
      timeout: timeout,
    );
  }
}

class _ShutdownHook {
  Future<void> Function()? _handler;

  void register(Future<void> Function()? handler) {
    _handler = handler;
  }

  Future<void> trigger() async {
    final fn = _handler;
    if (fn != null) {
      await fn();
    }
  }
}

/// Converts a [BenchmarkResult] into the canonical CLI JSON map.
Map<String, dynamic> benchmarkResultToCliJson(BenchmarkResult r) {
  return {
    'id': r.id,
    'status': r.status,
    'timestampUtc': r.timestamp.toUtc().toIso8601String(),
    'profileName': r.profileName,
    'target': r.targetHost,
    'port': r.port,
    'protocol': r.protocol,
    'direction': r.direction,
    'streams': r.streams,
    'durationSeconds': r.durationSeconds,
    'mbpsAvg': r.avgThroughputMbps,
    'mbpsPeak': r.peakThroughputMbps,
    'mbpsMin': r.minThroughputMbps,
    'totalBytes': r.totalBytes,
    'jitterMs': r.jitterMs,
    'packetLossPct': r.lossPercent,
    if (r.lostPackets != null) 'lostPackets': r.lostPackets,
    if (r.totalPackets != null) 'totalPackets': r.totalPackets,
    'retransmits': r.retransmits,
    'baselinePingMs': r.baselinePingMs,
    'loadedPingMs': r.loadedPingMs,
    'bufferbloatLatencyMs': r.bufferbloatDeltaMs,
    'sampleCount': r.samples.length,
    if (r.errorMessage != null && r.errorMessage!.isNotEmpty)
      'errorMessage': r.errorMessage,
  };
}

/// Parses a human-friendly bitrate string like `100M`, `1G`, `500K`, or `250`
/// into an integer Mbps value (>= 1).
int parseBitrateToMbps(String raw) {
  final trimmed = raw.trim().toUpperCase();
  final match = RegExp(r'^(\d+(?:\.\d+)?)\s*([KMG])?$').firstMatch(trimmed);
  if (match == null) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message:
          'Invalid --bitrate value "$raw". Expected formats like 100M, 1G, 500K, or 100.',
    );
  }
  final value = double.parse(match.group(1)!);
  if (value <= 0) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--bitrate must be greater than 0 (got "$raw").',
    );
  }
  final unit = match.group(2);
  final double mbps;
  switch (unit) {
    case 'G':
      mbps = value * 1000.0;
    case 'K':
      mbps = value / 1000.0;
    case 'M':
    case null:
      mbps = value;
    default:
      mbps = value;
  }
  final rounded = mbps.round();
  return rounded < 1 ? 1 : rounded;
}

int _parseIntOption(
  String? raw,
  String flagName, {
  required int defaultValue,
  int? min,
  int? max,
}) {
  if (raw == null || raw.trim().isEmpty) return defaultValue;
  final parsed = int.tryParse(raw.trim());
  if (parsed == null) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: 'Invalid integer value for --$flagName: "$raw".',
    );
  }
  if (min != null && parsed < min) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be >= $min (got $parsed).',
    );
  }
  if (max != null && parsed > max) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be <= $max (got $parsed).',
    );
  }
  return parsed;
}

int? _parseOptionalIntOption(
  String? raw,
  String flagName, {
  int? min,
  int? max,
}) {
  if (raw == null || raw.trim().isEmpty) return null;
  final parsed = int.tryParse(raw.trim());
  if (parsed == null) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: 'Invalid integer value for --$flagName: "$raw".',
    );
  }
  if (min != null && parsed < min) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be >= $min (got $parsed).',
    );
  }
  if (max != null && parsed > max) {
    throw SuiteCliException(
      exitCode: SuiteExitCode.usageError,
      code: 'INVALID_ARGUMENT',
      message: '--$flagName must be <= $max (got $parsed).',
    );
  }
  return parsed;
}

/// Shared execution helper used by both `run` CLI command and `POST /action/run`.
Future<BenchmarkResult> _executeBenchmarkHeadless({
  required BenchScoutCliRunner runner,
  required BenchmarkConfig config,
  required bool measureBufferbloat,
  required bool saveToHistory,
  String? customIperfPath,
  Duration? timeout,
}) async {
  final binaryInfo = await runner
      .createBinaryService(customPath: customIperfPath)
      .findBinary();
  if (!binaryInfo.isAvailable || binaryInfo.path == null) {
    throw const SuiteCliException(
      exitCode: SuiteExitCode.missingDependency,
      code: 'MISSING_DEPENDENCY',
      message:
          'iperf3 binary not found on PATH or standard install locations. '
          'Install iperf3 (e.g. apt install iperf3, brew install iperf3, or '
          'winget install ar51an.iPerf3) or pass --iperf-path.',
    );
  }

  final client = runner.createClientService();
  final pingService = measureBufferbloat ? runner.createPingService() : null;

  final execFuture = client.execute(
    binaryInfo.path!,
    config,
    supportsJsonStream: binaryInfo.supportsJsonStream,
    pingService: pingService,
  );

  final effectiveTimeout =
      timeout ?? Duration(seconds: config.durationSeconds + 30);

  BenchmarkResult result;
  try {
    await execFuture.timeout(
      effectiveTimeout,
      onTimeout: () {
        client.cancel();
        throw TimeoutException(
          'Benchmark timed out after ${effectiveTimeout.inSeconds}s.',
        );
      },
    );
    result = await client.resultFuture.timeout(const Duration(seconds: 5));
  } on TimeoutException {
    rethrow;
  }

  if (saveToHistory) {
    final db = runner.createDatabaseService();
    try {
      await db.init();
      db.saveResult(result);
    } finally {
      db.dispose();
    }
  }

  return result;
}

// =============================================================================
// run
// =============================================================================

class _RunCommand extends SuiteCliCommand {
  _RunCommand() {
    argParser
      ..addOption(
        'target',
        abbr: 'H',
        valueHelp: 'ip',
        help: 'Target iPerf3 server hostname or IP address.',
      )
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '5201',
        valueHelp: 'port',
        help: 'Target iPerf3 server port.',
      )
      ..addOption(
        'duration',
        abbr: 't',
        defaultsTo: '10',
        valueHelp: 'seconds',
        help: 'Test duration in seconds.',
      )
      ..addFlag(
        'udp',
        abbr: 'u',
        negatable: false,
        help: 'Run a UDP jitter/loss benchmark instead of TCP.',
      )
      ..addOption(
        'bitrate',
        abbr: 'b',
        defaultsTo: '100M',
        valueHelp: 'rate',
        help: 'Target UDP bitrate (e.g. 100M, 1G, 500K).',
      )
      ..addOption(
        'parallel',
        abbr: 'P',
        defaultsTo: '1',
        valueHelp: 'streams',
        help: 'Number of parallel client streams.',
      )
      ..addFlag(
        'reverse',
        abbr: 'R',
        negatable: false,
        help: 'Run in reverse mode (server sends, client receives).',
      )
      ..addFlag(
        'bidir',
        negatable: false,
        help: 'Run in bidirectional mode.',
      )
      ..addFlag(
        'bufferbloat',
        negatable: false,
        help: 'Measure idle and loaded ping RTT to calculate bufferbloat delta.',
      )
      ..addOption(
        'bind',
        abbr: 'B',
        valueHelp: 'ip',
        help: 'Local bind IP address (defaults to global --adapter-ip).',
      )
      ..addOption(
        'iperf-path',
        valueHelp: 'path',
        help: 'Explicit path to iperf3 executable.',
      )
      ..addFlag(
        'no-save',
        negatable: false,
        help: 'Do not persist this run to local SQLite history.',
      );
  }

  @override
  String get name => 'run';

  @override
  String get description =>
      'Run a TCP or UDP iPerf3 benchmark (with optional bufferbloat measurement).';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final results = argResults!;
    final target = (results.option('target') ?? '').trim();
    if (target.isEmpty) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'MISSING_ARGUMENT',
        message: 'Missing required --target <ip|host> option.',
      );
    }
    if (!NetworkValidator.isValidHost(target)) {
      return emitFailure(
        exitCode: SuiteExitCode.usageError,
        code: 'INVALID_ARGUMENT',
        message: 'Invalid --target host: "$target".',
      );
    }

    final port = _parseIntOption(
      results.option('port'),
      'port',
      defaultValue: 5201,
      min: 1,
      max: 65535,
    );
    final duration = _parseIntOption(
      results.option('duration'),
      'duration',
      defaultValue: 10,
      min: 1,
      max: 3600,
    );
    final parallel = _parseIntOption(
      results.option('parallel'),
      'parallel',
      defaultValue: 1,
      min: 1,
      max: 128,
    );
    final isUdp = results.flag('udp');
    final bitrateMbps = parseBitrateToMbps(results.option('bitrate') ?? '100M');
    final isReverse = results.flag('reverse');
    final isBidir = results.flag('bidir');
    final bufferbloat = results.flag('bufferbloat');
    final bindRaw = (results.option('bind') ?? suiteRunner.adapterIp)?.trim();
    final bindAddress =
        (bindRaw != null && bindRaw.isNotEmpty) ? bindRaw : null;
    final iperfPath = results.option('iperf-path')?.trim();
    final noSave = results.flag('no-save');

    final direction = isBidir
        ? 'bidirectional'
        : (isReverse ? 'download' : 'upload');

    if (suiteRunner.forceConnect) {
      final client = _benchRunner.resolveControlClient(
        timeoutOverride:
            suiteRunner.timeoutDuration ?? Duration(seconds: duration + 30),
      );
      final response = await client.invokeAction('run', {
        'target': target,
        'port': port,
        'duration': duration,
        'udp': isUdp,
        'bitrate': results.option('bitrate') ?? '100M',
        'parallel': parallel,
        'reverse': isReverse,
        'bidir': isBidir,
        'bufferbloat': bufferbloat,
        'bind': ?bindAddress,
        'noSave': noSave,
      });
      if (!response.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: response.error?.code ?? 'CONTROL_ERROR',
          message: response.error?.message ?? 'Control server returned error.',
          data: response.data,
        );
      }
      return emitSuccess(response.data);
    }

    final config = BenchmarkConfig(
      targetHost: target,
      port: port,
      protocol: isUdp ? 'udp' : 'tcp',
      direction: direction,
      streams: parallel,
      durationSeconds: duration,
      udpBandwidthMbps: bitrateMbps,
      profileName: bufferbloat
          ? 'CLI Bufferbloat Test'
          : (isUdp ? 'CLI UDP Benchmark' : 'CLI TCP Benchmark'),
      bindAddress: bindAddress,
    );

    final result = await _executeBenchmarkHeadless(
      runner: _benchRunner,
      config: config,
      measureBufferbloat: bufferbloat,
      saveToHistory: !noSave,
      customIperfPath: iperfPath,
      timeout: suiteRunner.timeoutDuration,
    );

    final payload = benchmarkResultToCliJson(result);
    if (!result.isSuccessful) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: 'BENCHMARK_FAILED',
        message: result.errorMessage ?? 'Benchmark did not complete cleanly.',
        data: payload,
      );
    }

    return emitSuccess(
      payload,
      tableRenderer: (_) => _renderBenchmarkTable(result),
    );
  }

  static String _renderBenchmarkTable(BenchmarkResult r) {
    final buf = StringBuffer();
    buf.writeln('Bench Scout Result (${r.protocol.toUpperCase()} ${r.direction})');
    buf.writeln('Target:          ${r.targetHost}:${r.port}');
    buf.writeln('Avg Throughput:  ${r.avgThroughputMbps.toStringAsFixed(2)} Mbps');
    buf.writeln('Peak / Min:      ${r.peakThroughputMbps.toStringAsFixed(2)} / ${r.minThroughputMbps.toStringAsFixed(2)} Mbps');
    buf.writeln('Retransmits:     ${r.retransmits}');
    if (r.jitterMs != null) {
      buf.writeln('Jitter:          ${r.jitterMs!.toStringAsFixed(3)} ms');
    }
    if (r.lossPercent != null) {
      buf.writeln('Packet Loss:     ${r.lossPercent!.toStringAsFixed(2)} %');
    }
    if (r.bufferbloatDeltaMs != null) {
      buf.writeln(
        'Bufferbloat:     +${r.bufferbloatDeltaMs!.toStringAsFixed(2)} ms '
        '(idle ${r.baselinePingMs?.toStringAsFixed(2) ?? '-'} ms -> '
        'loaded ${r.loadedPingMs?.toStringAsFixed(2) ?? '-'} ms)',
      );
    }
    return buf.toString().trimRight();
  }
}

// =============================================================================
// server start | stop
// =============================================================================

class _ServerCommand extends SuiteCliCommand {
  _ServerCommand(_ShutdownHook shutdownHook) {
    addSubcommand(_ServerStartSubcommand(shutdownHook));
    addSubcommand(_ServerStopSubcommand());
  }

  @override
  String get name => 'server';

  @override
  String get description =>
      'Start or stop a local iPerf3 server listener (headless or via --connect).';
}

class _ServerStartSubcommand extends SuiteCliCommand {
  _ServerStartSubcommand(this._shutdownHook) {
    argParser
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '5201',
        valueHelp: 'port',
        help: 'Port to listen on.',
      )
      ..addOption(
        'bind',
        abbr: 'B',
        valueHelp: 'ip',
        help: 'Local bind IP address (defaults to 0.0.0.0 or --adapter-ip).',
      )
      ..addOption(
        'duration',
        abbr: 'd',
        valueHelp: 'seconds',
        help: 'Optional auto-stop duration in seconds.',
      )
      ..addFlag(
        'one-off',
        abbr: '1',
        negatable: false,
        help: 'Handle one client connection and then exit (-1).',
      )
      ..addOption(
        'iperf-path',
        valueHelp: 'path',
        help: 'Explicit path to iperf3 executable.',
      );
  }

  final _ShutdownHook _shutdownHook;

  @override
  String get name => 'start';

  @override
  String get description => 'Start an iPerf3 server daemon.';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final results = argResults!;
    final port = _parseIntOption(
      results.option('port'),
      'port',
      defaultValue: 5201,
      min: 1,
      max: 65535,
    );
    final bindRaw = (results.option('bind') ?? suiteRunner.adapterIp)?.trim();
    final bindAddress =
        (bindRaw != null && bindRaw.isNotEmpty) ? bindRaw : '0.0.0.0';
    final durationSec = _parseOptionalIntOption(
      results.option('duration'),
      'duration',
      min: 1,
      max: 86400,
    );
    final oneOff = results.flag('one-off');
    final iperfPath = results.option('iperf-path')?.trim();

    if (suiteRunner.forceConnect) {
      final client = _benchRunner.resolveControlClient();
      final response = await client.invokeAction('server_start', {
        'port': port,
        'bind': bindAddress,
        'oneOff': oneOff,
      });
      if (!response.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: response.error?.code ?? 'CONTROL_ERROR',
          message: response.error?.message ?? 'Control server returned error.',
          data: response.data,
        );
      }
      return emitSuccess(response.data);
    }

    final binaryInfo = await _benchRunner
        .createBinaryService(customPath: iperfPath)
        .findBinary();
    if (!binaryInfo.isAvailable || binaryInfo.path == null) {
      return emitFailure(
        exitCode: SuiteExitCode.missingDependency,
        code: 'MISSING_DEPENDENCY',
        message: 'iperf3 binary not found; cannot start server.',
      );
    }

    final serverService = _benchRunner.createServerService();
    final done = Completer<void>();
    Timer? durationTimer;
    StreamSubscription<dynamic>? stateSub;

    Future<void> stopGracefully() async {
      durationTimer?.cancel();
      await serverService.stopServer();
      if (!done.isCompleted) {
        done.complete();
      }
    }

    _shutdownHook.register(stopGracefully);

    try {
      final started = await serverService.startServer(
        binaryPath: binaryInfo.path!,
        port: port,
        bindAddress: bindAddress,
        oneOff: oneOff,
      );
      if (!started) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: 'SERVER_START_FAILED',
          message:
              serverService.currentState.error ?? 'Failed to start iperf3 -s.',
        );
      }

      output.writeDiagnostic(
        'iPerf3 server listening on $bindAddress:$port'
        '${oneOff ? ' (one-off)' : ''}',
      );

      stateSub = serverService.stateStream.listen((state) {
        if (!state.isRunning && !done.isCompleted) {
          done.complete();
        }
      });

      final effectiveDuration = durationSec != null
          ? Duration(seconds: durationSec)
          : suiteRunner.timeoutDuration;
      if (effectiveDuration != null) {
        durationTimer = Timer(effectiveDuration, () {
          unawaited(stopGracefully());
        });
      }

      await done.future;

      final finalState = serverService.currentState;
      return emitSuccess({
        'port': port,
        'bindAddress': bindAddress,
        'oneOff': oneOff,
        'stopped': true,
        'logLineCount': finalState.logs.length,
        if (finalState.error != null) 'error': finalState.error,
      });
    } finally {
      _shutdownHook.register(null);
      durationTimer?.cancel();
      await stateSub?.cancel();
      await serverService.stopServer();
      serverService.dispose();
    }
  }
}

class _ServerStopSubcommand extends SuiteCliCommand {
  @override
  String get name => 'stop';

  @override
  String get description =>
      'Stop the iPerf3 server on a running Bench Scout GUI or serve instance.';

  @override
  String get executionMode => 'connect';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final client = _benchRunner.resolveControlClient();
    final response = await client.invokeAction('server_stop');
    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }
    return emitSuccess(response.data);
  }
}

// =============================================================================
// serve (headless iperf3 server + SuiteControlServer on 44110)
// =============================================================================

class _ServeCommand extends SuiteCliCommand {
  _ServeCommand(this._shutdownHook) {
    argParser
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '5201',
        valueHelp: 'port',
        help: 'iPerf3 server port to bind.',
      )
      ..addOption(
        'bind',
        abbr: 'B',
        valueHelp: 'ip',
        help: 'iPerf3 bind IP address (defaults to 0.0.0.0 or --adapter-ip).',
      )
      ..addOption(
        'control-port',
        valueHelp: 'port',
        help: 'Override SuiteControlServer port (default 44110).',
      )
      ..addOption(
        'control-host',
        valueHelp: 'host',
        help: 'Override SuiteControlServer host (default 127.0.0.1).',
      )
      ..addOption(
        'control-token',
        valueHelp: 'secret',
        help: 'Bearer token for SuiteControlServer.',
      )
      ..addFlag(
        'no-iperf',
        negatable: false,
        help: 'Start SuiteControlServer without launching iperf3 -s automatically.',
      )
      ..addOption(
        'iperf-path',
        valueHelp: 'path',
        help: 'Explicit path to iperf3 executable.',
      );
  }

  final _ShutdownHook _shutdownHook;

  @override
  String get name => 'serve';

  @override
  String get description =>
      'Run headless Bench Scout daemon (iperf3 server + SuiteControlServer on port 44110).';

  @override
  String get executionMode => 'serve';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final results = argResults!;
    final iperfPort = _parseIntOption(
      results.option('port'),
      'port',
      defaultValue: 5201,
      min: 1,
      max: 65535,
    );
    final bindRaw = (results.option('bind') ?? suiteRunner.adapterIp)?.trim();
    final bindAddress =
        (bindRaw != null && bindRaw.isNotEmpty) ? bindRaw : '0.0.0.0';
    final controlPort =
        _parseOptionalIntOption(
          results.option('control-port'),
          'control-port',
          min: 0,
          max: 65535,
        ) ??
        suiteRunner.controlPortOption ??
        SuiteControlPorts.benchScout;
    final controlHost =
        results.option('control-host')?.trim().isNotEmpty == true
            ? results.option('control-host')!.trim()
            : suiteRunner.controlHost;
    final controlToken =
        results.option('control-token')?.trim().isNotEmpty == true
            ? results.option('control-token')!.trim()
            : suiteRunner.controlToken;
    final noIperf = results.flag('no-iperf');
    final iperfPath = results.option('iperf-path')?.trim();

    final binaryInfo = await _benchRunner
        .createBinaryService(customPath: iperfPath)
        .findBinary();
    if (!noIperf && (!binaryInfo.isAvailable || binaryInfo.path == null)) {
      return emitFailure(
        exitCode: SuiteExitCode.missingDependency,
        code: 'MISSING_DEPENDENCY',
        message:
            'iperf3 binary not found; cannot start serve mode with iPerf3 server. '
            'Pass --no-iperf to run control server only.',
      );
    }

    final serverService = _benchRunner.createServerService();
    final shutdownCompleter = Completer<void>();
    BenchmarkResult? lastResult;

    late final SuiteControlServer controlServer;
    controlServer = SuiteControlServer(
      appId: benchScoutAppId,
      version: benchScoutVersion,
      port: controlPort,
      host: controlHost,
      mode: 'serve',
      authToken: controlToken,
      runtimeRegistry: SuiteRuntimeRegistry(),
      onStatus: () => {
        'iperfAvailable': binaryInfo.isAvailable,
        if (binaryInfo.version != null) 'iperfVersion': binaryInfo.version,
        'iperfServerRunning': serverService.currentState.isRunning,
        'iperfPort': serverService.currentState.port,
        'iperfBindAddress': serverService.currentState.boundAddress,
        'activeClients': serverService.currentState.activeClients,
        if (lastResult != null) 'lastResultId': lastResult!.id,
      },
      onCapabilities: () => {
        ...suiteRunner.describeCapabilities(),
        'actions': const ['run', 'server_start', 'server_stop', 'history_list'],
      },
      onResults: () async {
        final db = _benchRunner.createDatabaseService();
        try {
          await db.init();
          final runs = db.getRuns(limit: 20);
          return {
            'count': runs.length,
            if (lastResult != null)
              'lastResult': benchmarkResultToCliJson(lastResult!),
            'runs': runs.map(benchmarkResultToCliJson).toList(),
          };
        } finally {
          db.dispose();
        }
      },
      onAction: (actionName, params) async {
        switch (actionName) {
          case 'run':
            final target = (params['target'] as String? ?? '').trim();
            if (target.isEmpty || !NetworkValidator.isValidHost(target)) {
              throw ArgumentError('Valid "target" host is required.');
            }
            final port = (params['port'] as num?)?.toInt() ?? 5201;
            final duration = (params['duration'] as num?)?.toInt() ?? 10;
            final isUdp = params['udp'] == true;
            final bitrateRaw = params['bitrate']?.toString() ?? '100M';
            final bitrateMbps = parseBitrateToMbps(bitrateRaw);
            final parallel = (params['parallel'] as num?)?.toInt() ?? 1;
            final isReverse = params['reverse'] == true;
            final isBidir = params['bidir'] == true;
            final bufferbloat = params['bufferbloat'] == true;
            final bind = (params['bind'] as String?)?.trim();
            final noSave = params['noSave'] == true;

            final config = BenchmarkConfig(
              targetHost: target,
              port: port,
              protocol: isUdp ? 'udp' : 'tcp',
              direction: isBidir
                  ? 'bidirectional'
                  : (isReverse ? 'download' : 'upload'),
              streams: parallel,
              durationSeconds: duration,
              udpBandwidthMbps: bitrateMbps,
              profileName: bufferbloat
                  ? 'Serve Bufferbloat Test'
                  : (isUdp ? 'Serve UDP Benchmark' : 'Serve TCP Benchmark'),
              bindAddress: (bind != null && bind.isNotEmpty) ? bind : null,
            );
            final res = await _executeBenchmarkHeadless(
              runner: _benchRunner,
              config: config,
              measureBufferbloat: bufferbloat,
              saveToHistory: !noSave,
              customIperfPath: iperfPath,
            );
            lastResult = res;
            return benchmarkResultToCliJson(res);

          case 'server_start':
            final requestedPort =
                (params['port'] as num?)?.toInt() ?? iperfPort;
            final requestedBind =
                (params['bind'] as String?)?.trim().isNotEmpty == true
                    ? (params['bind'] as String).trim()
                    : bindAddress;
            final oneOff = params['oneOff'] == true;
            if (!binaryInfo.isAvailable || binaryInfo.path == null) {
              throw StateError('iperf3 binary not available.');
            }
            final ok = await serverService.startServer(
              binaryPath: binaryInfo.path!,
              port: requestedPort,
              bindAddress: requestedBind,
              oneOff: oneOff,
            );
            return {
              'started': ok,
              'port': requestedPort,
              'bindAddress': requestedBind,
              'oneOff': oneOff,
              if (serverService.currentState.error != null)
                'error': serverService.currentState.error,
            };

          case 'server_stop':
            await serverService.stopServer();
            return {
              'stopped': true,
              'iperfServerRunning': serverService.currentState.isRunning,
            };

          case 'history_list':
            final limit = (params['limit'] as num?)?.toInt() ?? 20;
            final protocol = params['protocol'] as String?;
            final search = params['search'] as String?;
            final db = _benchRunner.createDatabaseService();
            try {
              await db.init();
              final runs = db.getRuns(
                limit: limit,
                protocol: protocol,
                searchQuery: search,
              );
              return {
                'count': runs.length,
                'limit': limit,
                'runs': runs.map(benchmarkResultToCliJson).toList(),
              };
            } finally {
              db.dispose();
            }

          default:
            throw ArgumentError('Unknown action: $actionName');
        }
      },
      onShutdown: () async {
        await serverService.stopServer();
        if (!shutdownCompleter.isCompleted) {
          shutdownCompleter.complete();
        }
      },
    );

    Future<void> triggerShutdown() async {
      await serverService.stopServer();
      await controlServer.stop();
      if (!shutdownCompleter.isCompleted) {
        shutdownCompleter.complete();
      }
    }

    _shutdownHook.register(triggerShutdown);

    Timer? timeoutTimer;
    try {
      final boundControlPort = await controlServer.start();
      var iperfStarted = false;
      if (!noIperf) {
        iperfStarted = await serverService.startServer(
          binaryPath: binaryInfo.path!,
          port: iperfPort,
          bindAddress: bindAddress,
        );
        if (!iperfStarted) {
          await controlServer.stop();
          return emitFailure(
            exitCode: SuiteExitCode.runtimeError,
            code: 'SERVER_START_FAILED',
            message:
                serverService.currentState.error ??
                'Failed to start iperf3 server.',
          );
        }
      }

      output.writeDiagnostic(
        'Bench Scout serve ready — control http://$controlHost:$boundControlPort'
        '${iperfStarted ? ', iperf3 $bindAddress:$iperfPort' : ''}',
      );

      final maxDuration = suiteRunner.timeoutDuration;
      if (maxDuration != null) {
        timeoutTimer = Timer(maxDuration, () {
          unawaited(triggerShutdown());
        });
      }

      await shutdownCompleter.future;

      return emitSuccess({
        'controlHost': controlHost,
        'controlPort': boundControlPort,
        'iperfPort': iperfPort,
        'iperfBindAddress': bindAddress,
        'stopped': true,
      });
    } finally {
      _shutdownHook.register(null);
      timeoutTimer?.cancel();
      await serverService.stopServer();
      serverService.dispose();
      await controlServer.stop();
    }
  }
}

// =============================================================================
// history list
// =============================================================================

class _HistoryCommand extends SuiteCliCommand {
  _HistoryCommand() {
    addSubcommand(_HistoryListSubcommand());
  }

  @override
  String get name => 'history';

  @override
  String get description => 'Query stored Bench Scout benchmark history.';
}

class _HistoryListSubcommand extends SuiteCliCommand {
  _HistoryListSubcommand() {
    argParser
      ..addOption(
        'limit',
        abbr: 'n',
        defaultsTo: '20',
        valueHelp: 'count',
        help: 'Maximum number of recent runs to return.',
      )
      ..addOption(
        'protocol',
        allowed: const ['tcp', 'udp', 'all'],
        defaultsTo: 'all',
        help: 'Filter runs by protocol.',
      )
      ..addOption(
        'search',
        abbr: 's',
        valueHelp: 'query',
        help: 'Filter runs by target host or profile name.',
      );
  }

  @override
  String get name => 'list';

  @override
  String get description => 'List recent benchmark runs from local SQLite DB.';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final results = argResults!;
    final limit = _parseIntOption(
      results.option('limit'),
      'limit',
      defaultValue: 20,
      min: 1,
      max: 1000,
    );
    final protocol = results.option('protocol');
    final search = results.option('search')?.trim();

    if (suiteRunner.forceConnect) {
      final client = _benchRunner.resolveControlClient();
      final response = await client.invokeAction('history_list', {
        'limit': limit,
        if (protocol != null && protocol != 'all') 'protocol': protocol,
        if (search != null && search.isNotEmpty) 'search': search,
      });
      if (!response.ok) {
        return emitFailure(
          exitCode: SuiteExitCode.runtimeError,
          code: response.error?.code ?? 'CONTROL_ERROR',
          message: response.error?.message ?? 'Control server returned error.',
          data: response.data,
        );
      }
      return emitSuccess(response.data);
    }

    final db = _benchRunner.createDatabaseService();
    try {
      await db.init();
      final runs = db.getRuns(
        limit: limit,
        protocol: protocol == 'all' ? null : protocol,
        searchQuery: search,
      );
      final rows = runs.map(benchmarkResultToCliJson).toList(growable: false);

      return emitSuccess(
        {
          'count': rows.length,
          'limit': limit,
          'runs': rows,
        },
        tableRenderer: (_) {
          if (runs.isEmpty) return 'No benchmark runs recorded.';
          final buf = StringBuffer();
          buf.writeln(
            '${'TIMESTAMP'.padRight(22)} ${'TARGET'.padRight(20)} '
            '${'PROTO'.padRight(6)} ${'AVG MBPS'.padRight(10)} STATUS',
          );
          buf.writeln('-' * 72);
          for (final r in runs) {
            final ts = r.timestamp.toUtc().toIso8601String().substring(0, 19);
            final target = '${r.targetHost}:${r.port}';
            buf.writeln(
              '${ts.padRight(22)} ${target.padRight(20)} '
              '${r.protocol.toUpperCase().padRight(6)} '
              '${r.avgThroughputMbps.toStringAsFixed(1).padRight(10)} '
              '${r.status}',
            );
          }
          return buf.toString().trimRight();
        },
      );
    } finally {
      db.dispose();
    }
  }
}

// =============================================================================
// adapters
// =============================================================================

class _AdaptersCommand extends SuiteCliCommand {
  @override
  String get name => 'adapters';

  @override
  String get description => 'List available local IPv4 network adapters.';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final adapters =
        await _benchRunner.networkInterfaceService.getAvailableAdapters();
    final rows = adapters
        .map(
          (a) => {
            'name': a.name,
            'ipv4': a.ipAddress,
            'isLoopback': a.isLoopback,
            'isAll': a.ipAddress == '0.0.0.0',
          },
        )
        .toList(growable: false);

    return emitSuccess(
      {
        'count': rows.length,
        'adapters': rows,
      },
      tableRenderer: (_) {
        final buf = StringBuffer();
        buf.writeln('${'NAME'.padRight(28)} IPV4');
        buf.writeln('-' * 48);
        for (final row in rows) {
          buf.writeln(
            '${(row['name'] as String).padRight(28)} ${row['ipv4']}',
          );
        }
        return buf.toString().trimRight();
      },
    );
  }
}

// =============================================================================
// gui status | results | shutdown
// =============================================================================

class _GuiCommand extends SuiteCliCommand {
  _GuiCommand() {
    addSubcommand(
      _GuiActionSubcommand('status', 'Query GET /status on running instance.'),
    );
    addSubcommand(
      _GuiActionSubcommand(
        'results',
        'Query GET /results on running instance.',
      ),
    );
    addSubcommand(
      _GuiActionSubcommand(
        'shutdown',
        'Send POST /shutdown to running instance.',
      ),
    );
  }

  @override
  String get name => 'gui';

  @override
  String get description =>
      'Inspect or shut down a running Bench Scout GUI or serve instance.';
}

class _GuiActionSubcommand extends SuiteCliCommand {
  _GuiActionSubcommand(this.name, this.description);

  @override
  final String name;

  @override
  final String description;

  @override
  String get executionMode => 'connect';

  BenchScoutCliRunner get _benchRunner => suiteRunner as BenchScoutCliRunner;

  @override
  Future<int> run() async {
    final client = _benchRunner.resolveControlClient();

    final SuiteCliEnvelope response;
    switch (name) {
      case 'status':
        response = await client.getStatus();
      case 'results':
        response = await client.getResults();
      case 'shutdown':
        response = await client.shutdown();
      default:
        return emitFailure(
          exitCode: SuiteExitCode.usageError,
          code: 'UNKNOWN_SUBCOMMAND',
          message: 'Unknown gui subcommand: $name',
        );
    }

    if (!response.ok) {
      return emitFailure(
        exitCode: SuiteExitCode.runtimeError,
        code: response.error?.code ?? 'CONTROL_ERROR',
        message: response.error?.message ?? 'Control server returned error.',
        data: response.data,
      );
    }

    return emitSuccess(response.data);
  }
}
