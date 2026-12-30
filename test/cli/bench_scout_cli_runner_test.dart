import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bench_scout/cli/bench_scout_cli_runner.dart';
import 'package:bench_scout/data/services/iperf/iperf_binary_service.dart';
import 'package:bench_scout/data/services/iperf/iperf_client_service.dart';
import 'package:bench_scout/data/services/network/network_interface_service.dart';
import 'package:bench_scout/data/services/ping/bufferbloat_ping_service.dart';
import 'package:bench_scout/domain/models/benchmark_config.dart';
import 'package:bench_scout/domain/models/benchmark_result.dart';
import 'package:bench_scout/domain/models/live_sample.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:network_suite_shared/network_suite_shared_core.dart';

class _FakeBinaryService extends IPerfBinaryService {
  _FakeBinaryService(this.info);

  final IPerfBinaryInfo info;

  @override
  Future<IPerfBinaryInfo> findBinary() async => info;
}

class _FakeClientService extends IPerfClientService {
  _FakeClientService(this.resultToReturn);

  final BenchmarkResult resultToReturn;
  BenchmarkConfig? lastConfig;
  bool? lastHadPingService;
  final Completer<BenchmarkResult> _completer = Completer<BenchmarkResult>();

  @override
  Future<BenchmarkResult> get resultFuture => _completer.future;

  @override
  Future<void> execute(
    String binaryPath,
    BenchmarkConfig config, {
    bool supportsJsonStream = false,
    BufferbloatPingService? pingService,
  }) async {
    lastConfig = config;
    lastHadPingService = pingService != null;
    if (!_completer.isCompleted) {
      _completer.complete(resultToReturn);
    }
  }
}

void main() {
  group('BenchScoutCliRunner', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('bench_scout_cli_test_');
    });

    tearDown(() async {
      SuitePaths.resetOverrides();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('version and capabilities emit valid envelopes', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final runner = BenchScoutCliRunner(
        outSink: out,
        errSink: err,
        hasTerminal: false,
      );

      final code = await runner.run(['--data-dir', tempDir.path, 'version']);
      expect(code, SuiteExitCode.ok);
      final json = jsonDecode(out.toString()) as Map<String, dynamic>;
      expect(json['ok'], isTrue);
      final data = json['data'] as Map<String, dynamic>;
      expect(data['appId'], 'bench-scout');
      expect(data['defaultControlPort'], 44110);
      expect(data['isSandboxed'], isTrue);

      out.clear();
      final capCode = await runner.run(['capabilities']);
      expect(capCode, SuiteExitCode.ok);
      final capJson = jsonDecode(out.toString()) as Map<String, dynamic>;
      final capData = capJson['data'] as Map<String, dynamic>;
      final cmdNames = (capData['commands'] as List<dynamic>)
          .map((c) => (c as Map<String, dynamic>)['name'])
          .toList();
      expect(
        cmdNames,
        containsAll(['run', 'server', 'serve', 'history', 'adapters', 'gui']),
      );
    });

    test('parseBitrateToMbps parses K, M, G, and raw values', () {
      expect(parseBitrateToMbps('100M'), 100);
      expect(parseBitrateToMbps('1G'), 1000);
      expect(parseBitrateToMbps('2.5G'), 2500);
      expect(parseBitrateToMbps('500K'), 1);
      expect(parseBitrateToMbps('250'), 250);
      expect(
        () => parseBitrateToMbps('invalid'),
        throwsA(isA<SuiteCliException>()),
      );
    });

    test('adapters lists injected network interfaces', () async {
      final out = StringBuffer();
      final runner = BenchScoutCliRunner(
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
        networkInterfaceService: NetworkInterfaceService(
          interfaceProvider: () async => [
            (name: 'eth0', addresses: ['192.168.10.5']),
          ],
        ),
      );

      final code = await runner.run(['adapters']);
      expect(code, SuiteExitCode.ok);
      final json = jsonDecode(out.toString()) as Map<String, dynamic>;
      final adapters = (json['data'] as Map<String, dynamic>)['adapters'] as List;
      expect(adapters.any((a) => (a as Map)['ipv4'] == '192.168.10.5'), isTrue);
    });

    test('run returns exit code 2 when --target is missing', () async {
      final out = StringBuffer();
      final runner = BenchScoutCliRunner(
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
      );

      final code = await runner.run(['run']);
      expect(code, SuiteExitCode.usageError);
      final json = jsonDecode(out.toString()) as Map<String, dynamic>;
      expect(json['ok'], isFalse);
      expect((json['error'] as Map)['code'], 'MISSING_ARGUMENT');
    });

    test('run returns exit code 5 when iperf3 is not installed', () async {
      final out = StringBuffer();
      final runner = BenchScoutCliRunner(
        outSink: out,
        errSink: StringBuffer(),
        hasTerminal: false,
        binaryServiceFactory: ({String? customPath}) =>
            _FakeBinaryService(const IPerfBinaryInfo(isAvailable: false)),
      );

      final code = await runner.run([
        '--data-dir',
        tempDir.path,
        'run',
        '--target',
        '127.0.0.1',
      ]);
      expect(code, SuiteExitCode.missingDependency);
      final json = jsonDecode(out.toString()) as Map<String, dynamic>;
      expect(json['ok'], isFalse);
      expect((json['error'] as Map)['code'], 'MISSING_DEPENDENCY');
    });

    test(
      'run supports custom --port, returns canonical metrics, and saves to history',
      () async {
        final fakeResult = BenchmarkResult(
          id: 'run-cli-1',
          timestamp: DateTime.utc(2026, 12, 30, 2, 0, 0),
          profileName: 'CLI Bufferbloat Test',
          targetHost: '127.0.0.1',
          port: 15201,
          protocol: 'udp',
          direction: 'download',
          streams: 4,
          durationSeconds: 3,
          avgThroughputMbps: 912.5,
          peakThroughputMbps: 940.0,
          minThroughputMbps: 890.0,
          totalBytes: 342000000,
          jitterMs: 0.42,
          lossPercent: 0.15,
          lostPackets: 3,
          totalPackets: 2000,
          retransmits: 2,
          baselinePingMs: 1.2,
          loadedPingMs: 8.7,
          bufferbloatDeltaMs: 7.5,
          samples: const [
            LiveSample(
              interval: 1,
              secondsElapsed: 1.0,
              throughputMbps: 912.5,
            ),
          ],
          status: 'completed',
        );
        late _FakeClientService capturedClient;

        final out = StringBuffer();
        final runner = BenchScoutCliRunner(
          outSink: out,
          errSink: StringBuffer(),
          hasTerminal: false,
          binaryServiceFactory: ({String? customPath}) => _FakeBinaryService(
            const IPerfBinaryInfo(
              isAvailable: true,
              path: '/usr/bin/iperf3',
              version: 'iperf 3.19.1',
              parsedMajor: 3,
              parsedMinor: 19,
              parsedPatch: 1,
            ),
          ),
          clientServiceFactory: () {
            capturedClient = _FakeClientService(fakeResult);
            return capturedClient;
          },
        );

        final code = await runner.run([
          '--data-dir',
          tempDir.path,
          'run',
          '--target',
          '127.0.0.1',
          '--port',
          '15201',
          '--duration',
          '3',
          '--udp',
          '--bitrate',
          '250M',
          '--parallel',
          '4',
          '--reverse',
          '--bufferbloat',
        ]);
        expect(code, SuiteExitCode.ok);

        expect(capturedClient.lastConfig?.port, 15201);
        expect(capturedClient.lastConfig?.protocol, 'udp');
        expect(capturedClient.lastConfig?.udpBandwidthMbps, 250);
        expect(capturedClient.lastConfig?.streams, 4);
        expect(capturedClient.lastConfig?.direction, 'download');
        expect(capturedClient.lastHadPingService, isTrue);

        final json = jsonDecode(out.toString()) as Map<String, dynamic>;
        final data = json['data'] as Map<String, dynamic>;
        expect(data['port'], 15201);
        expect(data['mbpsAvg'], 912.5);
        expect(data['jitterMs'], 0.42);
        expect(data['packetLossPct'], 0.15);
        expect(data['retransmits'], 2);
        expect(data['bufferbloatLatencyMs'], 7.5);

        // Verify history list reads the saved run from the sandboxed DB
        out.clear();
        final histCode = await runner.run([
          '--data-dir',
          tempDir.path,
          'history',
          'list',
          '--limit',
          '5',
        ]);
        expect(histCode, SuiteExitCode.ok);
        final histJson = jsonDecode(out.toString()) as Map<String, dynamic>;
        final histData = histJson['data'] as Map<String, dynamic>;
        expect(histData['count'], 1);
        final runs = histData['runs'] as List<dynamic>;
        expect((runs.first as Map)['id'], 'run-cli-1');
        expect((runs.first as Map)['port'], 15201);
      },
    );

    test(
      'serve --no-iperf registers runtime entry and responds to gui status/results/shutdown',
      () async {
        final serveOut = StringBuffer();
        final serveErr = StringBuffer();
        final serveRunner = BenchScoutCliRunner(
          outSink: serveOut,
          errSink: serveErr,
          hasTerminal: false,
          binaryServiceFactory: ({String? customPath}) =>
              _FakeBinaryService(const IPerfBinaryInfo(isAvailable: false)),
        );

        final serveFuture = serveRunner.run([
          '--data-dir',
          tempDir.path,
          'serve',
          '--no-iperf',
          '--control-port',
          '0',
        ]);

        // Wait for run/bench-scout.json to appear in sandboxed data dir
        final registry = SuiteRuntimeRegistry(dataDirOverride: tempDir.path);
        SuiteRuntimeEntry? entry;
        for (var i = 0; i < 40 && entry == null; i++) {
          entry = registry.readEntry('bench-scout');
          if (entry == null) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }
        expect(entry, isNotNull);
        expect(entry!.mode, 'serve');
        expect(entry.port, greaterThan(0));

        // Query status via gui status
        final cliOut = StringBuffer();
        final cliRunner = BenchScoutCliRunner(
          outSink: cliOut,
          errSink: StringBuffer(),
          hasTerminal: false,
        );
        final statusCode = await cliRunner.run([
          '--data-dir',
          tempDir.path,
          'gui',
          'status',
        ]);
        expect(statusCode, SuiteExitCode.ok);
        final statusJson = jsonDecode(cliOut.toString()) as Map<String, dynamic>;
        expect((statusJson['data'] as Map)['appId'], 'bench-scout');
        expect((statusJson['data'] as Map)['mode'], 'serve');

        // Query results via gui results
        cliOut.clear();
        final resCode = await cliRunner.run([
          '--data-dir',
          tempDir.path,
          'gui',
          'results',
        ]);
        expect(resCode, SuiteExitCode.ok);

        // Shut down via gui shutdown
        cliOut.clear();
        final shutCode = await cliRunner.run([
          '--data-dir',
          tempDir.path,
          'gui',
          'shutdown',
        ]);
        expect(shutCode, SuiteExitCode.ok);

        final serveExitCode = await serveFuture.timeout(
          const Duration(seconds: 5),
        );
        expect(serveExitCode, SuiteExitCode.ok);
        expect(registry.readEntry('bench-scout'), isNull);
      },
    );
  });
}
