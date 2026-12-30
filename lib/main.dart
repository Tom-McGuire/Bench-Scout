import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:network_suite_shared/network_suite_shared.dart';
import 'package:provider/provider.dart';
import 'cli/bench_scout_cli_runner.dart';
import 'data/repositories/benchmark_repository.dart';
import 'domain/models/launch_adapter_config.dart';
import 'ui/theme/app_theme.dart';
import 'ui/view_models/benchmark_view_model.dart';
import 'ui/view_models/server_view_model.dart';
import 'ui/views/home_screen.dart';

void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final launchAdapterConfig = LaunchAdapterConfig.fromArgs(args);
  final repository = BenchmarkRepository();
  try {
    await SharedDeviceDatabase.instance.init();
  } catch (_) {}
  final initialMode = await SharedDeviceDatabase.instance.getThemeMode();
  AppTheme.isDark = (initialMode == 'dark');

  final controlServer = _createGuiControlServer(repository);
  try {
    await controlServer.start();
  } catch (_) {
    // Non-fatal if control port 44110 is already in use by another instance.
  }

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(
          create: (_) => BenchmarkViewModel(
            repository: repository,
            initialAdapterConfig: launchAdapterConfig,
          ),
        ),
        ChangeNotifierProvider(
          create: (_) => ServerViewModel(
            repository: repository,
            initialAdapterConfig: launchAdapterConfig,
          ),
        ),
      ],
      child: BenchScoutApp(controlServer: controlServer),
    ),
  );
}

SuiteControlServer _createGuiControlServer(BenchmarkRepository repository) {
  return SuiteControlServer(
    appId: benchScoutAppId,
    version: benchScoutVersion,
    port: SuiteControlPorts.benchScout,
    mode: 'gui',
    runtimeRegistry: SuiteRuntimeRegistry(),
    onStatus: () {
      final serverState = repository.currentServerState;
      final binary = repository.binaryInfo;
      int totalRuns = 0;
      try {
        totalRuns = repository.getTotalRunCount();
      } catch (_) {}
      return {
        'iperfAvailable': binary.isAvailable,
        if (binary.version != null) 'iperfVersion': binary.version,
        'iperfServerRunning': serverState.isRunning,
        'iperfPort': serverState.port,
        'iperfBindAddress': serverState.boundAddress,
        'activeClients': serverState.activeClients,
        'totalRuns': totalRuns,
      };
    },
    onCapabilities: () => {
      'appId': benchScoutAppId,
      'appName': 'Bench Scout',
      'version': benchScoutVersion,
      'mode': 'gui',
      'defaultControlPort': SuiteControlPorts.benchScout,
      'actions': const ['server_start', 'server_stop', 'history_list'],
    },
    onResults: () {
      try {
        final runs = repository.getHistoricalRuns(limit: 20);
        return {
          'count': runs.length,
          'runs': runs.map(benchmarkResultToCliJson).toList(),
        };
      } catch (_) {
        return const {'count': 0, 'runs': <Object>[]};
      }
    },
    onAction: (actionName, params) async {
      switch (actionName) {
        case 'server_start':
          final port = (params['port'] as num?)?.toInt() ?? 5201;
          final bind = (params['bind'] as String?)?.trim().isNotEmpty == true
              ? (params['bind'] as String).trim()
              : '0.0.0.0';
          final oneOff = params['oneOff'] == true;
          final started = await repository.startServer(
            port: port,
            bindAddress: bind,
            oneOff: oneOff,
          );
          return {
            'started': started,
            'port': port,
            'bindAddress': bind,
            'oneOff': oneOff,
          };
        case 'server_stop':
          await repository.stopServer();
          return {'stopped': true};
        case 'history_list':
          final limit = (params['limit'] as num?)?.toInt() ?? 20;
          final protocol = params['protocol'] as String?;
          final search = params['search'] as String?;
          final runs = repository.getHistoricalRuns(
            limit: limit,
            protocol: protocol,
            searchQuery: search,
          );
          return {
            'count': runs.length,
            'limit': limit,
            'runs': runs.map(benchmarkResultToCliJson).toList(),
          };
        default:
          throw ArgumentError('Unknown action: $actionName');
      }
    },
    onShutdown: () async {
      repository.cancelActiveBenchmark();
      await repository.stopServer();
      Future<void>.delayed(const Duration(milliseconds: 100), () {
        exit(0);
      });
    },
  );
}

class BenchScoutApp extends StatefulWidget {
  const BenchScoutApp({
    super.key,
    this.sharedDatabase,
    this.controlServer,
  });

  final SharedDeviceDatabase? sharedDatabase;
  final SuiteControlServer? controlServer;

  @override
  State<BenchScoutApp> createState() => _BenchScoutAppState();
}

class _BenchScoutAppState extends State<BenchScoutApp>
    with WidgetsBindingObserver {
  StreamSubscription<void>? _dbSub;
  String _themeMode = AppTheme.isDark ? 'dark' : 'light';

  SharedDeviceDatabase get _db =>
      widget.sharedDatabase ?? SharedDeviceDatabase.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncTheme();
    _dbSub = _db.onDatabaseChanged.listen((_) {
      _syncTheme();
    });
  }

  Future<void> _syncTheme() async {
    final mode = await _db.getThemeMode();
    if (!mounted) return;
    if (mode != _themeMode || (mode == 'dark') != AppTheme.isDark) {
      setState(() {
        _themeMode = mode;
        AppTheme.isDark = (mode == 'dark');
      });
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    await widget.controlServer?.stop();
    return AppExitResponse.exit;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dbSub?.cancel();
    unawaited(widget.controlServer?.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Bench Scout • Local Network Benchmarker & iPerf3 Station',
      debugShowCheckedModeBanner: false,
      themeMode: AppTheme.isDark ? ThemeMode.dark : ThemeMode.light,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      home: KeyedSubtree(
        key: ValueKey(_themeMode),
        child: const HomeScreen(),
      ),
    );
  }
}
