import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_music/main.dart';
import 'package:aura_music/services/player_service.dart';
import 'package:aura_music/services/storage_service.dart';
import 'package:aura_music/services/update_platform.dart';
import 'package:aura_music/services/update_service.dart';
import 'package:aura_music/services/youtube_service.dart';
import 'package:aura_music/theme/app_theme.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

class _FakeUpdatePlatform implements UpdatePlatform {
  int versionCode;
  String versionName;
  int sdkInt = 34;
  bool officialBuild;
  bool canInstall;
  String installResult;

  int openSettingsCalls = 0;
  final List<String> installCalls = <String>[];
  Completer<void>? onInstallCalled;
  InstallStatusCallback? _onInstallStatus;

  _FakeUpdatePlatform({
    this.versionCode = 1,
    this.versionName = '1.0.0',
    this.officialBuild = true,
    this.canInstall = true,
    this.installResult = 'committed',
  });

  @override
  set onInstallStatus(InstallStatusCallback? callback) {
    _onInstallStatus = callback;
  }

  void emitInstallStatus(String status, [String? message]) {
    _onInstallStatus?.call(status, message);
  }

  @override
  Future<int> getVersionCode() async => versionCode;

  @override
  Future<String> getVersionName() async => versionName;

  @override
  Future<int> getSdkInt() async => sdkInt;

  @override
  Future<bool> isOfficialBuild() async => officialBuild;

  @override
  Future<bool> canInstallPackages() async => canInstall;

  @override
  Future<void> openInstallPermissionSettings() async {
    openSettingsCalls++;
  }

  @override
  Future<String> installApk(String path) async {
    installCalls.add(path);
    final completer = onInstallCalled;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    return installResult;
  }
}

typedef _UiTestEnv = ({
  Directory stateDir,
  Directory downloadDir,
  _FakeUpdatePlatform platform,
  MusicStorageService storage,
  PlayerService player,
  YoutubeDownloadService youtube,
  UpdateService update,
});

final List<int> _sampleApkBytes = List<int>.generate(100000, (i) => i % 251);
final String _sampleSha256 = sha256.convert(_sampleApkBytes).toString();

String _manifestJson({
  String versionName = '1.1.0',
  int versionCode = 2,
  int minSdk = 24,
  String publishedAt = '2026-11-29',
  String apkUrl = 'https://aura-musica.vercel.app/aura-1.1.0.apk',
  String? sha256Hex,
  int? size,
  List<String> notesEs = const [
    'Mejoras en el reproductor.',
    'Descargas más estables.',
  ],
}) {
  return jsonEncode({
    'schema': 1,
    'versionName': versionName,
    'versionCode': versionCode,
    'minSdk': minSdk,
    'publishedAt': publishedAt,
    'apk': {
      'url': apkUrl,
      'sha256': sha256Hex ?? _sampleSha256,
      'size': size ?? _sampleApkBytes.length,
    },
    'notes': {
      'es': notesEs,
      'en': ['Player improvements.'],
    },
  });
}

Future<_UiTestEnv> _createEnv(
  WidgetTester tester, {
  required http.Client client,
  _FakeUpdatePlatform? platform,
}) async {
  return (await tester.runAsync(() async {
    final stateDir = await Directory.systemTemp.createTemp('aura_ui_state_');
    final downloadDir = await Directory.systemTemp.createTemp('aura_ui_dl_');
    final fakePlatform = platform ?? _FakeUpdatePlatform();
    final storage = MusicStorageService();
    final player = PlayerService();
    final youtube = YoutubeDownloadService();
    final update = UpdateService(
      platform: fakePlatform,
      client: client,
      stateDirectory: () async => stateDir,
      downloadDirectory: () async => downloadDir,
    );
    await update.load();
    return (
      stateDir: stateDir,
      downloadDir: downloadDir,
      platform: fakePlatform,
      storage: storage,
      player: player,
      youtube: youtube,
      update: update,
    );
  }))!;
}

Future<void> _disposeEnv(WidgetTester tester, _UiTestEnv env) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.runAsync(() async {
    await env.update.load();
    env.update.dispose();
    env.youtube.dispose();
    env.player.dispose();
    env.storage.dispose();
    for (final dir in [env.stateDir, env.downloadDir]) {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    }
  });
}

Widget _buildApp(_UiTestEnv env) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: env.storage),
      ChangeNotifierProvider.value(value: env.player),
      ChangeNotifierProvider.value(value: env.youtube),
      ChangeNotifierProvider.value(value: env.update),
    ],
    child: const AuraMusicApp(),
  );
}

/// Completer creado en tiempo real: uno creado dentro del reloj simulado de
/// la prueba programa su respuesta en ese reloj, que no avanza mientras se
/// espera con `tester.runAsync`, y la prueba se queda colgada.
Future<Completer<void>> _realCompleter(WidgetTester tester) async =>
    (await tester.runAsync(() async => Completer<void>()))!;

void main() {
  testWidgets(
    'el banner aparece con una versión nueva y desaparece al tocar «Ahora no»',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = await _createEnv(
        tester,
        client: MockClient((_) async => http.Response(_manifestJson(), 200)),
      );

      try {
        await tester.runAsync(() => env.update.checkNow());
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        expect(find.text('Aura 1.1.0 disponible'), findsOneWidget);
        expect(find.text('Ver novedades'), findsOneWidget);
        expect(find.byTooltip('Ahora no'), findsOneWidget);

        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(find.byTooltip('Ahora no'));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pumpAndSettle();
        await tester.runAsync(() => env.update.load());
        await tester.pump();

        expect(env.update.showBanner, isFalse);
        expect(find.text('Aura 1.1.0 disponible'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeEnv(tester, env);
      }
    },
  );

  testWidgets(
    'la hoja muestra novedades y «Actualizar» pasa por «Descargando…» hasta «Abriendo el instalador…»',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final releaseSecondChunk = await _realCompleter(tester);
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(_manifestJson());
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }

        Stream<List<int>> apkStream() async* {
          yield _sampleApkBytes.sublist(0, 50000);
          await releaseSecondChunk.future;
          yield _sampleApkBytes.sublist(50000);
        }

        return http.StreamedResponse(
          apkStream(),
          200,
          contentLength: _sampleApkBytes.length,
        );
      });

      final env = await _createEnv(tester, client: client);
      final downloadingReached = await _realCompleter(tester);
      final installingReached = await _realCompleter(tester);
      final installCalled = await _realCompleter(tester);
      env.platform.onInstallCalled = installCalled;
      env.update.addListener(() {
        if (env.update.status == UpdateStatus.downloading &&
            env.update.progress > 0 &&
            !downloadingReached.isCompleted) {
          downloadingReached.complete();
        }
        if (env.update.status == UpdateStatus.installing &&
            !installingReached.isCompleted) {
          installingReached.complete();
        }
      });

      try {
        await tester.runAsync(() => env.update.checkNow());
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        await tester.tap(find.text('Ver novedades'));
        await tester.pumpAndSettle();

        expect(find.text('Aura 1.1.0'), findsOneWidget);
        expect(find.text('0.1 MB · publicada el 29/11/2026'), findsOneWidget);
        expect(find.text('Mejoras en el reproductor.'), findsOneWidget);
        expect(find.text('Descargas más estables.'), findsOneWidget);
        expect(find.text('Actualizar'), findsOneWidget);

        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(find.text('Actualizar'));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(() => downloadingReached.future);
        await tester.pump();

        expect(find.byType(LinearProgressIndicator), findsOneWidget);
        expect(find.text('Descargando… 50 %'), findsOneWidget);

        releaseSecondChunk.complete();
        await tester.runAsync(
          () => Future.wait<void>([
            installingReached.future,
            installCalled.future,
          ]),
        );
        await tester.pump();

        expect(find.text('Abriendo el instalador…'), findsOneWidget);
        expect(
          env.platform.installCalls,
          ['${env.downloadDir.path}/aura-1.1.0.apk'],
        );
        expect(tester.takeException(), isNull);
      } finally {
        if (!releaseSecondChunk.isCompleted) {
          releaseSecondChunk.complete();
        }
        await _disposeEnv(tester, env);
      }
    },
  );

  testWidgets(
    'sin permiso muestra «Permitir» y al volver al primer plano reintenta instalar',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(_manifestJson());
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(_sampleApkBytes),
          200,
          contentLength: _sampleApkBytes.length,
        );
      });

      final platform = _FakeUpdatePlatform(canInstall: false);
      final env = await _createEnv(tester, client: client, platform: platform);
      final needsPermissionReached = await _realCompleter(tester);
      final installingReached = await _realCompleter(tester);
      final installCalled = await _realCompleter(tester);
      platform.onInstallCalled = installCalled;
      env.update.addListener(() {
        if (env.update.status == UpdateStatus.needsPermission &&
            !needsPermissionReached.isCompleted) {
          needsPermissionReached.complete();
        }
        if (env.update.status == UpdateStatus.installing &&
            !installingReached.isCompleted) {
          installingReached.complete();
        }
      });

      try {
        await tester.runAsync(() => env.update.checkNow());
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        await tester.tap(find.text('Ver novedades'));
        await tester.pumpAndSettle();
        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(find.text('Actualizar'));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(() => needsPermissionReached.future);
        await tester.pump();

        expect(
          find.text(
            'Para actualizar, permite que Aura instale aplicaciones. Solo se usa para sus propias actualizaciones.',
          ),
          findsOneWidget,
        );
        expect(find.text('Permitir'), findsOneWidget);
        expect(platform.installCalls, isEmpty);

        await tester.tap(find.text('Permitir'));
        await tester.pump();
        expect(platform.openSettingsCalls, 1);

        platform.canInstall = true;
        // Sale y vuelve del ajuste de Android: el reintento instala de verdad,
        // así que el cambio de ciclo de vida va en tiempo real.
        await tester.runAsync(() async {
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.paused,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.hidden,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.inactive,
          );
          tester.binding.handleAppLifecycleStateChanged(
            AppLifecycleState.resumed,
          );
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(
          () => Future.wait<void>([
            installingReached.future,
            installCalled.future,
          ]),
        );
        await tester.pump();

        expect(find.text('Abriendo el instalador…'), findsOneWidget);
        expect(
          platform.installCalls,
          ['${env.downloadDir.path}/aura-1.1.0.apk'],
        );
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeEnv(tester, env);
      }
    },
  );

  testWidgets(
    'en Ajustes, «Buscar actualizaciones» con la misma versión muestra «Aura está al día»',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final platform = _FakeUpdatePlatform(
        versionCode: 2,
        versionName: '1.1.0',
      );
      final env = await _createEnv(
        tester,
        platform: platform,
        client: MockClient(
          (_) async => http.Response(
            _manifestJson(versionCode: 2, versionName: '1.1.0'),
            200,
          ),
        ),
      );
      final upToDateReached = await _realCompleter(tester);
      env.update.addListener(() {
        if (env.update.status == UpdateStatus.upToDate &&
            !upToDateReached.isCompleted) {
          upToDateReached.complete();
        }
      });

      try {
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        await tester.tap(find.byTooltip('Ajustes'));
        await tester.pumpAndSettle();

        final searchUpdatesTile = find.text('Buscar actualizaciones');
        await tester.ensureVisible(searchUpdatesTile);
        expect(find.text('Versión 1.1.0'), findsOneWidget);

        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(searchUpdatesTile);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(() async {
          await upToDateReached.future;
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();

        expect(find.text('Configuración'), findsNothing);
        expect(find.text('Aura está al día'), findsOneWidget);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeEnv(tester, env);
      }
    },
  );

  testWidgets(
    'en Ajustes, si la copia no es oficial muestra el aviso correspondiente',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = await _createEnv(
        tester,
        platform: _FakeUpdatePlatform(officialBuild: false),
        client: MockClient((_) async => http.Response('', 500)),
      );
      final notOfficialReached = await _realCompleter(tester);
      env.update.addListener(() {
        if (env.update.status == UpdateStatus.notOfficial &&
            !notOfficialReached.isCompleted) {
          notOfficialReached.complete();
        }
      });

      try {
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        await tester.tap(find.byTooltip('Ajustes'));
        await tester.pumpAndSettle();

        final searchUpdatesTile = find.text('Buscar actualizaciones');
        await tester.ensureVisible(searchUpdatesTile);
        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(searchUpdatesTile);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(() async {
          await notOfficialReached.future;
          await Future<void>.delayed(Duration.zero);
        });
        await tester.pumpAndSettle();

        expect(
          find.text(
            'Esta copia no es la oficial: descarga Aura desde aura-musica.vercel.app',
          ),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeEnv(tester, env);
      }
    },
  );

  testWidgets(
    'ante error en la hoja muestra el mensaje en AppTheme.danger y permite «Reintentar»',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(_manifestJson());
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(_sampleApkBytes),
          200,
          contentLength: _sampleApkBytes.length,
        );
      });

      final platform = _FakeUpdatePlatform(
        installResult: 'error:Error en paquete',
      );
      final env = await _createEnv(tester, client: client, platform: platform);
      final errorReached = await _realCompleter(tester);
      final installingReached = await _realCompleter(tester);
      var errorSeen = false;
      env.update.addListener(() {
        if (env.update.status == UpdateStatus.error &&
            !errorReached.isCompleted) {
          errorSeen = true;
          errorReached.complete();
        }
        if (errorSeen &&
            env.update.status == UpdateStatus.installing &&
            !installingReached.isCompleted) {
          installingReached.complete();
        }
      });

      try {
        await tester.runAsync(() => env.update.checkNow());
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        await tester.tap(find.text('Ver novedades'));
        await tester.pumpAndSettle();
        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(find.text('Actualizar'));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(() => errorReached.future);
        await tester.pump();

        final errorFinder = find.text('Error en paquete');
        expect(errorFinder, findsOneWidget);
        expect(tester.widget<Text>(errorFinder).style?.color, AppTheme.danger);
        expect(find.text('Reintentar'), findsOneWidget);

        platform.installResult = 'committed';
        final installCalled = await _realCompleter(tester);
        platform.onInstallCalled = installCalled;
        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(find.text('Reintentar'));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.runAsync(
          () => Future.wait<void>([
            installingReached.future,
            installCalled.future,
          ]),
        );
        await tester.pump();

        expect(find.text('Abriendo el instalador…'), findsOneWidget);
        expect(platform.installCalls, hasLength(2));
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeEnv(tester, env);
      }
    },
  );

  testWidgets(
    'el interruptor de Ajustes cambia autoCheck y persiste la preferencia',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(392, 851);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final env = await _createEnv(
        tester,
        client: MockClient((_) async => http.Response('', 500)),
      );

      try {
        await tester.pumpWidget(_buildApp(env));
        await tester.pump();

        await tester.tap(find.byTooltip('Ajustes'));
        await tester.pumpAndSettle();

        final switchFinder = find.widgetWithText(
          SwitchListTile,
          'Buscar actualizaciones automáticamente',
        );
        await tester.ensureVisible(switchFinder);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isTrue);

        // Lo que toca dispara escrituras o descargas reales: en tiempo real.
        await tester.runAsync(() async {
          await tester.tap(switchFinder);
          await Future<void>.delayed(const Duration(milliseconds: 20));
        });
        await tester.pump();

        expect(env.update.autoCheck, isFalse);
        expect(tester.widget<SwitchListTile>(switchFinder).value, isFalse);

        await tester.runAsync(() => env.update.load());
        expect(env.update.autoCheck, isFalse);
        expect(tester.takeException(), isNull);
      } finally {
        await _disposeEnv(tester, env);
      }
    },
  );
}
