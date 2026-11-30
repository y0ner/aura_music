import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:aura_music/services/update_platform.dart';
import 'package:aura_music/services/update_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeUpdatePlatform implements UpdatePlatform {
  int versionCode;
  String versionName;
  int sdkInt;
  bool officialBuild;
  bool canInstall;
  String installResult;

  int openSettingsCalls = 0;
  final List<String> installCalls = <String>[];
  InstallStatusCallback? _onInstallStatus;

  FakeUpdatePlatform({
    this.versionCode = 1,
    this.versionName = '1.0.0',
    this.sdkInt = 34,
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
    return installResult;
  }
}

String _manifestJson({
  int schema = 1,
  String versionName = '1.1.0',
  int versionCode = 2,
  int minSdk = 24,
  String apkUrl = 'https://aura-musica.vercel.app/aura-1.1.0.apk',
  required String sha256Hex,
  required int size,
}) {
  return jsonEncode({
    'schema': schema,
    'versionName': versionName,
    'versionCode': versionCode,
    'minSdk': minSdk,
    'publishedAt': '2026-11-29',
    'apk': {
      'url': apkUrl,
      'sha256': sha256Hex,
      'size': size,
    },
    'notes': {
      'es': ['Correcciones generales.'],
      'en': ['General fixes.'],
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory stateDir;
  late Directory downloadDir;
  late FakeUpdatePlatform platform;
  late DateTime currentNow;
  final List<int> sampleApkBytes = List<int>.generate(1000, (i) => i % 251);
  late String sampleSha256;

  setUp(() async {
    stateDir = await Directory.systemTemp.createTemp('update_state_test');
    downloadDir = await Directory.systemTemp.createTemp('update_download_test');
    platform = FakeUpdatePlatform();
    currentNow = DateTime.utc(2026, 11, 29, 12, 0);
    sampleSha256 = sha256.convert(sampleApkBytes).toString();
  });

  tearDown(() async {
    if (await stateDir.exists()) {
      await stateDir.delete(recursive: true);
    }
    if (await downloadDir.exists()) {
      await downloadDir.delete(recursive: true);
    }
  });

  UpdateService createService({
    required http.Client client,
    FakeUpdatePlatform? customPlatform,
  }) {
    return UpdateService(
      platform: customPlatform ?? platform,
      client: client,
      stateDirectory: () async => stateDir,
      downloadDirectory: () async => downloadDir,
      now: () => currentNow,
    );
  }

  group('load y estado persistido', () {
    test('al arrancar borra la APK de una actualización anterior', () async {
      await downloadDir.create(recursive: true);
      final oldApk = File('${downloadDir.path}/aura-1.1.0.apk');
      final partial = File('${downloadDir.path}/aura-1.2.0.apk.part');
      final other = File('${downloadDir.path}/nota.txt');
      await oldApk.writeAsBytes(List<int>.filled(1024, 7));
      await partial.writeAsBytes([1, 2, 3]);
      await other.writeAsString('se queda');

      final service = createService(
        client: MockClient((_) async => http.Response('', 500)),
      );
      addTearDown(service.dispose);
      await service.load();

      expect(await oldApk.exists(), isFalse);
      expect(await partial.exists(), isFalse);
      expect(await other.exists(), isTrue);
    });

    test('usa valores por defecto si falta el archivo o está corrupto', () async {
      final service = createService(
        client: MockClient((_) async => http.Response('', 500)),
      );
      addTearDown(service.dispose);

      await service.load();
      expect(service.autoCheck, isTrue);
      expect(service.installedVersionName, '1.0.0');
      expect(service.status, UpdateStatus.idle);

      final stateFile = File('${stateDir.path}/update_state.json');
      await stateFile.writeAsString('{json corrupto');
      await service.load();
      expect(service.autoCheck, isTrue);
      expect(service.showBanner, isFalse);

      await stateFile.writeAsString('[1, 2, 3]');
      await service.load();
      expect(service.autoCheck, isTrue);
    });
  });

  group('checkOnStartup', () {
    test(
      'con lastCheck de hace 1 h no hace petición; con 25 h sí consulta',
      () async {
        var requests = 0;
        final stateFile = File('${stateDir.path}/update_state.json');
        final oneHourAgo = currentNow.subtract(const Duration(hours: 1));
        await stateFile.writeAsString(
          jsonEncode({
            'autoCheck': true,
            'lastCheck': oneHourAgo.toIso8601String(),
          }),
        );

        final client = MockClient((request) async {
          requests++;
          return http.Response(
            _manifestJson(
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          );
        });

        final service1 = createService(client: client);
        addTearDown(service1.dispose);
        await service1.load();
        await service1.checkOnStartup();
        expect(requests, 0);
        expect(service1.status, UpdateStatus.idle);

        final twentyFiveHoursAgo = currentNow.subtract(
          const Duration(hours: 25),
        );
        await stateFile.writeAsString(
          jsonEncode({
            'autoCheck': true,
            'lastCheck': twentyFiveHoursAgo.toIso8601String(),
          }),
        );

        final service2 = createService(client: client);
        addTearDown(service2.dispose);
        await service2.load();
        await service2.checkOnStartup();
        expect(requests, 1);
        expect(service2.status, UpdateStatus.available);
        expect(service2.available?.versionCode, 2);
        expect(service2.showBanner, isTrue);

        // Una hora más tarde en otra instancia no repite la petición.
        currentNow = currentNow.add(const Duration(hours: 1));
        final service3 = createService(client: client);
        addTearDown(service3.dispose);
        await service3.load();
        await service3.checkOnStartup();
        expect(requests, 1);
      },
    );

    test('con autoCheck en false no hace nada', () async {
      var requests = 0;
      final service = createService(
        client: MockClient((_) async {
          requests++;
          return http.Response('', 200);
        }),
      );
      addTearDown(service.dispose);

      await service.load();
      await service.setAutoCheck(false);
      await service.checkOnStartup();

      expect(requests, 0);
      expect(service.status, UpdateStatus.idle);
    });

    test('si no es compilación oficial no hace nada', () async {
      platform.officialBuild = false;
      var requests = 0;
      final service = createService(
        client: MockClient((_) async {
          requests++;
          return http.Response('', 200);
        }),
      );
      addTearDown(service.dispose);

      await service.load();
      await service.checkOnStartup();

      expect(requests, 0);
      expect(service.status, UpdateStatus.idle);
    });

    test('si minSdk remoto es mayor que el dispositivo no ofrece actualización', () async {
      platform.sdkInt = 28;
      final service = createService(
        client: MockClient(
          (_) async => http.Response(
            _manifestJson(
              minSdk: 30,
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        ),
      );
      addTearDown(service.dispose);

      await service.load();
      await service.checkOnStartup();

      expect(service.available, isNull);
      expect(service.showBanner, isFalse);
      expect(service.status, UpdateStatus.idle);
    });

    test('errores de red o servidor dejan el estado en idle', () async {
      final service = createService(
        client: MockClient((_) async => http.Response('error', 500)),
      );
      addTearDown(service.dispose);

      await service.load();
      await service.checkOnStartup();

      expect(service.status, UpdateStatus.idle);
      expect(service.errorMessage, isNull);
    });
  });

  group('checkNow', () {
    test('devuelve notOfficial cuando la compilación no es oficial', () async {
      platform.officialBuild = false;
      final service = createService(
        client: MockClient((_) async => http.Response('', 200)),
      );
      addTearDown(service.dispose);

      await service.checkNow();
      expect(service.status, UpdateStatus.notOfficial);
      expect(service.available, isNull);
    });

    test('devuelve upToDate cuando la versión remota no supera la instalada o minSdk es mayor', () async {
      platform.versionCode = 2;
      final sameVersionService = createService(
        client: MockClient(
          (_) async => http.Response(
            _manifestJson(
              versionCode: 2,
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        ),
      );
      addTearDown(sameVersionService.dispose);

      await sameVersionService.checkNow();
      expect(sameVersionService.status, UpdateStatus.upToDate);
      expect(sameVersionService.available, isNull);

      platform.versionCode = 1;
      platform.sdkInt = 24;
      final highSdkService = createService(
        client: MockClient(
          (_) async => http.Response(
            _manifestJson(
              versionCode: 2,
              minSdk: 29,
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        ),
      );
      addTearDown(highSdkService.dispose);

      await highSdkService.checkNow();
      expect(highSdkService.status, UpdateStatus.upToDate);
      expect(highSdkService.available, isNull);
    });

    test('devuelve available aunque lastCheck sea reciente', () async {
      final stateFile = File('${stateDir.path}/update_state.json');
      await stateFile.writeAsString(
        jsonEncode({
          'autoCheck': true,
          'lastCheck': currentNow
              .subtract(const Duration(minutes: 5))
              .toIso8601String(),
        }),
      );

      final service = createService(
        client: MockClient(
          (_) async => http.Response(
            _manifestJson(
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        ),
      );
      addTearDown(service.dispose);

      await service.load();
      await service.checkNow();

      expect(service.status, UpdateStatus.available);
      expect(service.available?.versionName, '1.1.0');
      expect(service.showBanner, isTrue);
    });

    test('devuelve error ante HTTP 500, JSON inválido o fallo de red', () async {
      final error500 = createService(
        client: MockClient((_) async => http.Response('fail', 500)),
      );
      addTearDown(error500.dispose);

      await error500.checkNow();
      expect(error500.status, UpdateStatus.error);
      expect(error500.errorMessage, 'No se pudo buscar actualizaciones');

      final invalidJson = createService(
        client: MockClient(
          (_) async => http.Response(
            _manifestJson(
              schema: 2,
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        ),
      );
      addTearDown(invalidJson.dispose);

      await invalidJson.checkNow();
      expect(invalidJson.status, UpdateStatus.error);
      expect(invalidJson.errorMessage, 'No se pudo buscar actualizaciones');

      final networkDown = createService(
        client: MockClient(
          (_) async => throw const SocketException('Sin conexión'),
        ),
      );
      addTearDown(networkDown.dispose);

      await networkDown.checkNow();
      expect(networkDown.status, UpdateStatus.error);
      expect(networkDown.errorMessage, 'No se pudo buscar actualizaciones');
    });
  });

  group('downloadAndInstall y ciclo de instalación', () {
    test(
      'descarga correcta limpia APKs viejas, reporta progreso, verifica SHA-256 e instala',
      () async {
        final staleApk = File('${downloadDir.path}/aura-0.9.0.apk');
        await staleApk.writeAsBytes([9, 9, 9]);

        final observedStatuses = <UpdateStatus>[];
        final progressUpdates = <double>[];

        final client = MockClient.streaming((request, bodyStream) async {
          if (request.url.path.endsWith('version.json')) {
            final manifestBytes = utf8.encode(
              _manifestJson(
                sha256Hex: sampleSha256,
                size: sampleApkBytes.length,
              ),
            );
            return http.StreamedResponse(
              Stream<List<int>>.value(manifestBytes),
              200,
              contentLength: manifestBytes.length,
            );
          }
          // 200 trozos de 5 bytes (0.5 % cada uno) para comprobar el límite ≥ 1 %.
          final chunks = <List<int>>[];
          for (var offset = 0; offset < sampleApkBytes.length; offset += 5) {
            chunks.add(sampleApkBytes.sublist(offset, offset + 5));
          }
          return http.StreamedResponse(
            Stream<List<int>>.fromIterable(chunks),
            200,
            contentLength: sampleApkBytes.length,
          );
        });

        final service = createService(client: client);
        addTearDown(service.dispose);
        service.addListener(() {
          observedStatuses.add(service.status);
          if (service.status == UpdateStatus.downloading) {
            progressUpdates.add(service.progress);
          }
        });

        await service.checkNow();
        await service.downloadAndInstall();

        final expectedPath = '${downloadDir.path}/aura-1.1.0.apk';
        expect(await staleApk.exists(), isFalse);
        expect(await File(expectedPath).exists(), isTrue);
        expect(platform.installCalls, [expectedPath]);
        expect(service.status, UpdateStatus.installing);
        expect(observedStatuses, contains(UpdateStatus.downloading));
        expect(observedStatuses, contains(UpdateStatus.verifying));
        expect(progressUpdates.length, greaterThan(1));
        expect(progressUpdates.length, lessThanOrEqualTo(101));
        expect(service.progress, 1.0);
      },
    );

    test('SHA-256 distinto pasa a error y borra el archivo descargado', () async {
      final wrongSha = 'a' * 64;
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(
            _manifestJson(sha256Hex: wrongSha, size: sampleApkBytes.length),
          );
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(sampleApkBytes),
          200,
          contentLength: sampleApkBytes.length,
        );
      });

      final service = createService(client: client);
      addTearDown(service.dispose);

      await service.checkNow();
      await service.downloadAndInstall();

      expect(service.status, UpdateStatus.error);
      expect(
        service.errorMessage,
        'La descarga no coincide con la publicada; no se instaló.',
      );
      expect(platform.installCalls, isEmpty);
      expect(await downloadDir.list().toList(), isEmpty);
    });

    test('fallo de red al descargar pasa a error y borra el archivo parcial', () async {
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(
            _manifestJson(
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
          );
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }
        Stream<List<int>> brokenStream() async* {
          yield sampleApkBytes.sublist(0, 100);
          throw const SocketException('Conexión interrumpida');
        }

        return http.StreamedResponse(
          brokenStream(),
          200,
          contentLength: sampleApkBytes.length,
        );
      });

      final service = createService(client: client);
      addTearDown(service.dispose);

      await service.checkNow();
      await service.downloadAndInstall();

      expect(service.status, UpdateStatus.error);
      expect(service.errorMessage, 'No se pudo descargar la actualización.');
      expect(await downloadDir.list().toList(), isEmpty);
    });

    test(
      'sin permiso pasa a needsPermission y retryInstall llama a installApk',
      () async {
        platform.canInstall = false;
        var apkDownloads = 0;

        final client = MockClient.streaming((request, _) async {
          if (request.url.path.endsWith('version.json')) {
            final bytes = utf8.encode(
              _manifestJson(
                sha256Hex: sampleSha256,
                size: sampleApkBytes.length,
              ),
            );
            return http.StreamedResponse(
              Stream<List<int>>.value(bytes),
              200,
              contentLength: bytes.length,
            );
          }
          apkDownloads++;
          return http.StreamedResponse(
            Stream<List<int>>.value(sampleApkBytes),
            200,
            contentLength: sampleApkBytes.length,
          );
        });

        final service = createService(client: client);
        addTearDown(service.dispose);

        await service.checkNow();
        await service.downloadAndInstall();

        expect(service.status, UpdateStatus.needsPermission);
        expect(platform.installCalls, isEmpty);

        await service.openInstallPermissionSettings();
        expect(platform.openSettingsCalls, 1);

        platform.canInstall = true;
        await service.retryInstall();

        final expectedPath = '${downloadDir.path}/aura-1.1.0.apk';
        expect(apkDownloads, 1);
        expect(platform.installCalls, [expectedPath]);
        expect(service.status, UpdateStatus.installing);
      },
    );

    test('onInstallStatus maneja cancelled, failure y success', () async {
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(
            _manifestJson(
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
          );
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(sampleApkBytes),
          200,
          contentLength: sampleApkBytes.length,
        );
      });

      final service = createService(client: client);
      addTearDown(service.dispose);

      await service.checkNow();
      await service.downloadAndInstall();
      expect(service.status, UpdateStatus.installing);

      platform.emitInstallStatus('cancelled');
      expect(service.status, UpdateStatus.readyToInstall);

      await service.retryInstall();
      expect(platform.installCalls, hasLength(2));
      expect(service.status, UpdateStatus.installing);

      platform.emitInstallStatus('failure', 'Firma incompatible');
      expect(service.status, UpdateStatus.error);
      expect(service.errorMessage, 'Firma incompatible');

      platform.emitInstallStatus('success');
      expect(service.status, UpdateStatus.idle);
      expect(service.available, isNull);
      expect(service.showBanner, isFalse);
    });

    test('installApk responde needs_permission o error:<mensaje>', () async {
      final client = MockClient.streaming((request, _) async {
        if (request.url.path.endsWith('version.json')) {
          final bytes = utf8.encode(
            _manifestJson(
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
          );
          return http.StreamedResponse(
            Stream<List<int>>.value(bytes),
            200,
            contentLength: bytes.length,
          );
        }
        return http.StreamedResponse(
          Stream<List<int>>.value(sampleApkBytes),
          200,
          contentLength: sampleApkBytes.length,
        );
      });

      platform.installResult = 'needs_permission';
      final service = createService(client: client);
      addTearDown(service.dispose);

      await service.checkNow();
      await service.downloadAndInstall();
      expect(service.status, UpdateStatus.needsPermission);

      platform.installResult = 'error:ruta no permitida';
      await service.retryInstall();
      expect(service.status, UpdateStatus.error);
      expect(service.errorMessage, 'ruta no permitida');
    });
  });

  group('dismissBanner y persistencia', () {
    test(
      'showBanner queda en false y se conserva en otro servicio con el mismo directorio',
      () async {
        final client = MockClient(
          (_) async => http.Response(
            _manifestJson(
              versionCode: 2,
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        );

        final service1 = createService(client: client);
        addTearDown(service1.dispose);
        await service1.load();
        await service1.checkNow();

        expect(service1.showBanner, isTrue);
        await service1.dismissBanner();
        expect(service1.showBanner, isFalse);
        expect(service1.status, UpdateStatus.available);

        final service2 = createService(client: client);
        addTearDown(service2.dispose);
        await service2.load();
        await service2.checkNow();

        expect(service2.status, UpdateStatus.available);
        expect(service2.available?.versionCode, 2);
        expect(service2.showBanner, isFalse);

        // Si se publica una versión más nueva, el banner vuelve a mostrarse.
        final newerClient = MockClient(
          (_) async => http.Response(
            _manifestJson(
              versionName: '1.2.0',
              versionCode: 3,
              sha256Hex: sampleSha256,
              size: sampleApkBytes.length,
            ),
            200,
          ),
        );
        final service3 = createService(client: newerClient);
        addTearDown(service3.dispose);
        await service3.load();
        await service3.checkNow();

        expect(service3.available?.versionCode, 3);
        expect(service3.showBanner, isTrue);
      },
    );
  });

  group('MethodChannelUpdatePlatform', () {
    test('fuera de Android no invoca al canal y devuelve false en isOfficialBuild', () async {
      const channel = MethodChannel(MethodChannelUpdatePlatform.channelName);
      var channelCalled = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            channelCalled = true;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final nonAndroid = MethodChannelUpdatePlatform(isAndroid: false);
      expect(await nonAndroid.isOfficialBuild(), isFalse);
      expect(await nonAndroid.getVersionCode(), 0);
      expect(await nonAndroid.getVersionName(), '');
      expect(await nonAndroid.getSdkInt(), 0);
      expect(await nonAndroid.canInstallPackages(), isFalse);
      await nonAndroid.openInstallPermissionSettings();
      expect(await nonAndroid.installApk('/tmp/a.apk'), startsWith('error:'));
      expect(channelCalled, isFalse);
    });

    test('en Android invoca los 7 métodos del canal y recibe onInstallStatus', () async {
      const channel = MethodChannel(MethodChannelUpdatePlatform.channelName);
      final calls = <MethodCall>[];

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'getVersionCode':
                return 5;
              case 'getVersionName':
                return '1.2.0';
              case 'getSdkInt':
                return 35;
              case 'isOfficialBuild':
                return true;
              case 'canInstallPackages':
                return true;
              case 'openInstallPermissionSettings':
                return null;
              case 'installApk':
                return 'committed';
              default:
                return null;
            }
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );

      final androidPlatform = MethodChannelUpdatePlatform(isAndroid: true);
      expect(await androidPlatform.getVersionCode(), 5);
      expect(await androidPlatform.getVersionName(), '1.2.0');
      expect(await androidPlatform.getSdkInt(), 35);
      expect(await androidPlatform.isOfficialBuild(), isTrue);
      expect(await androidPlatform.canInstallPackages(), isTrue);
      await androidPlatform.openInstallPermissionSettings();
      expect(
        await androidPlatform.installApk('/cache/updates/aura-1.2.0.apk'),
        'committed',
      );

      expect(
        calls.map((c) => c.method).toList(),
        [
          'getVersionCode',
          'getVersionName',
          'getSdkInt',
          'isOfficialBuild',
          'canInstallPackages',
          'openInstallPermissionSettings',
          'installApk',
        ],
      );
      expect(
        calls.last.arguments,
        {'path': '/cache/updates/aura-1.2.0.apk'},
      );

      String? receivedStatus;
      String? receivedMessage;
      androidPlatform.onInstallStatus = (status, message) {
        receivedStatus = status;
        receivedMessage = message;
      };

      final encoded = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onInstallStatus', {
          'status': 'failure',
          'message': 'Error de firma',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            MethodChannelUpdatePlatform.channelName,
            encoded,
            null,
          );

      expect(receivedStatus, 'failure');
      expect(receivedMessage, 'Error de firma');
    });
  });
}
