import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../models/update_info.dart';
import 'artwork_store.dart';
import 'update_platform.dart';

/// Estados posibles del flujo de actualización dentro de la app.
enum UpdateStatus {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  readyToInstall,
  needsPermission,
  installing,
  notOfficial,
  error,
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value => _value!;

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}

/// Gestiona la búsqueda, descarga, verificación SHA-256 e instalación de
/// actualizaciones oficiales de Aura Music.
class UpdateService extends ChangeNotifier {
  static final Uri defaultManifestUri = Uri.parse(
    'https://aura-musica.vercel.app/version.json',
  );
  static const Duration startupCheckInterval = Duration(hours: 24);
  static const Duration _requestTimeout = Duration(seconds: 20);
  static const Duration _downloadChunkTimeout = Duration(seconds: 30);
  static const String _stateFileName = 'update_state.json';
  static const String _stateTempFileName = 'update_state.json.tmp';

  static const String checkErrorMessage = 'No se pudo buscar actualizaciones';
  static const String downloadErrorMessage =
      'No se pudo descargar la actualización.';
  static const String integrityErrorMessage =
      'La descarga no coincide con la publicada; no se instaló.';

  final UpdatePlatform _platform;
  final http.Client _client;
  final bool _ownsClient;
  final DirectoryProvider _stateDirectory;
  final DirectoryProvider _downloadDirectory;
  final Uri _manifestUri;
  final DateTime Function() _now;

  UpdateStatus _status = UpdateStatus.idle;
  UpdateInfo? _available;
  double _progress = 0.0;
  String? _errorMessage;
  bool _autoCheck = true;
  DateTime? _lastCheck;
  int? _dismissedVersionCode;
  String? _installedVersionName;

  File? _downloadedApkFile;
  int? _verifiedVersionCode;
  bool _disposed = false;
  Future<void> _writeChain = Future<void>.value();

  UpdateService({
    required this._platform,
    http.Client? client,
    DirectoryProvider? stateDirectory,
    DirectoryProvider? downloadDirectory,
    Uri? manifestUri,
    DateTime Function()? now,
  }) : _ownsClient = client == null,
       _client = client ?? http.Client(),
       _stateDirectory = stateDirectory ?? getApplicationSupportDirectory,
       _downloadDirectory = downloadDirectory ?? _defaultDownloadDirectory,
       _manifestUri = manifestUri ?? defaultManifestUri,
       _now = now ?? DateTime.now {
    _platform.onInstallStatus = _handleInstallStatus;
  }

  static Future<Directory> _defaultDownloadDirectory() async =>
      Directory('${(await getTemporaryDirectory()).path}/updates');

  UpdateStatus get status => _status;
  UpdateInfo? get available => _available;
  double get progress => _progress;
  String? get errorMessage => _errorMessage;
  bool get autoCheck => _autoCheck;
  String? get installedVersionName => _installedVersionName;

  /// Verdadero cuando hay una versión disponible que el usuario no descartó.
  bool get showBanner =>
      _available != null && _available!.versionCode != _dismissedVersionCode;

  bool get _isBusy =>
      _status == UpdateStatus.checking ||
      _status == UpdateStatus.downloading ||
      _status == UpdateStatus.verifying ||
      _status == UpdateStatus.installing;

  /// Carga el estado guardado en `update_state.json` y la versión instalada.
  Future<void> load() async {
    await _writeChain;
    if (_disposed) return;

    _resetPersistedDefaults();

    try {
      final dir = await _stateDirectory();
      final file = File('${dir.path}/$_stateFileName');
      if (!await file.exists()) {
        debugPrint(
          'update_state: archivo no encontrado (${file.path}), usando valores por defecto',
        );
      } else {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          debugPrint(
            'update_state: formato JSON inválido, usando valores por defecto',
          );
        } else {
          final rawAutoCheck = decoded['autoCheck'];
          if (rawAutoCheck is bool) {
            _autoCheck = rawAutoCheck;
          }

          final rawLastCheck = decoded['lastCheck'];
          if (rawLastCheck is String && rawLastCheck.trim().isNotEmpty) {
            final parsed = DateTime.tryParse(rawLastCheck.trim())?.toUtc();
            if (parsed == null) {
              debugPrint('update_state: lastCheck inválido ($rawLastCheck)');
            } else {
              _lastCheck = parsed;
            }
          }

          final rawDismissed = decoded['dismissedVersionCode'];
          if (rawDismissed is int) {
            _dismissedVersionCode = rawDismissed;
          }
        }
      }
    } catch (e) {
      _resetPersistedDefaults();
      debugPrint('update_state: error leyendo estado ($e), usando valores por defecto');
    }

    if (_disposed) return;

    try {
      final name = (await _platform.getVersionName()).trim();
      _installedVersionName = name.isEmpty ? null : name;
    } catch (e) {
      debugPrint('update: error leyendo versionName instalada ($e)');
    }

    // Una APK que sigue en la carpeta de descargas viene de una sesión
    // anterior: o ya se instaló (Android reabrió la app en la versión nueva)
    // o se abandonó. Se borra para no dejar ~22 MB en la caché del teléfono.
    if (_downloadedApkFile == null && !_isBusy) {
      await _cleanupLeftoverApks();
    }

    _notify();
  }

  Future<void> _cleanupLeftoverApks() async {
    try {
      final dir = await _downloadDirectory();
      if (await dir.exists()) await _cleanupOldApks(dir);
    } catch (e) {
      debugPrint('update: no se pudo limpiar descargas anteriores ($e)');
    }
  }

  void _resetPersistedDefaults() {
    _autoCheck = true;
    _lastCheck = null;
    _dismissedVersionCode = null;
  }

  /// Consulta al iniciar la app si procede (autoCheck, oficial y >= 24 h).
  ///
  /// Los fallos silencian el error dejando el estado en `idle`.
  Future<void> checkOnStartup() async {
    if (_disposed || _isBusy || !_autoCheck) return;

    final bool official;
    try {
      official = await _platform.isOfficialBuild();
    } catch (e) {
      debugPrint('update: error comprobando firma oficial ($e)');
      return;
    }
    if (_disposed || !official) return;

    final nowUtc = _now().toUtc();
    if (_lastCheck != null &&
        nowUtc.difference(_lastCheck!) < startupCheckInterval) {
      return;
    }

    await _checkRemote(manual: false);
  }

  /// Consulta manualmente sin límite de frecuencia.
  Future<void> checkNow() async {
    if (_disposed || _isBusy) return;

    _errorMessage = null;
    _status = UpdateStatus.checking;
    _notify();

    final bool official;
    try {
      official = await _platform.isOfficialBuild();
    } catch (e) {
      if (_disposed) return;
      debugPrint('update: error comprobando firma oficial ($e)');
      _errorMessage = checkErrorMessage;
      _status = UpdateStatus.error;
      _notify();
      return;
    }
    if (_disposed) return;

    if (!official) {
      _clearAvailableAndArtifact();
      _status = UpdateStatus.notOfficial;
      _notify();
      return;
    }

    await _checkRemote(manual: true);
  }

  Future<void> _checkRemote({required bool manual}) async {
    if (!manual) {
      _errorMessage = null;
      _status = UpdateStatus.checking;
      _notify();
    }

    try {
      final response = await _client
          .get(_manifestUri)
          .timeout(_requestTimeout);
      if (_disposed) return;

      if (response.statusCode != 200) {
        debugPrint(
          'update: HTTP ${response.statusCode} al consultar $_manifestUri',
        );
        _finishCheckError(manual: manual);
        return;
      }

      final body = _decodeJsonBody(response);
      final info = UpdateInfo.tryParse(body);
      if (info == null) {
        _finishCheckError(manual: manual);
        return;
      }

      _lastCheck = _now().toUtc();
      await _saveState();
      if (_disposed) return;

      final installedCode = await _platform.getVersionCode();
      final sdkInt = await _platform.getSdkInt();
      final versionName = (await _platform.getVersionName()).trim();
      if (_disposed) return;

      if (versionName.isNotEmpty) {
        _installedVersionName = versionName;
      }

      if (info.versionCode > installedCode && info.minSdk <= sdkInt) {
        if (_verifiedVersionCode != info.versionCode) {
          _downloadedApkFile = null;
          _verifiedVersionCode = null;
          _progress = 0.0;
        }
        _available = info;
        _errorMessage = null;
        _status = UpdateStatus.available;
      } else {
        _clearAvailableAndArtifact();
        _errorMessage = null;
        _status = manual ? UpdateStatus.upToDate : UpdateStatus.idle;
      }
      _notify();
    } catch (e) {
      if (_disposed) return;
      debugPrint('update: error consultando actualizaciones ($e)');
      _finishCheckError(manual: manual);
    }
  }

  void _finishCheckError({required bool manual}) {
    if (manual) {
      _errorMessage = checkErrorMessage;
      _status = UpdateStatus.error;
    } else {
      _errorMessage = null;
      _status = UpdateStatus.idle;
    }
    _notify();
  }

  String _decodeJsonBody(http.Response response) {
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    if (contentType.contains('charset=')) {
      return response.body;
    }
    try {
      return utf8.decode(response.bodyBytes);
    } on FormatException {
      return response.body;
    }
  }

  /// Descarga la APK disponible, verifica su tamaño y SHA-256 por trozos e
  /// inicia la instalación nativa.
  Future<void> downloadAndInstall() async {
    if (_disposed || _isBusy) return;
    final info = _available;
    if (info == null) return;

    _errorMessage = null;
    _progress = 0.0;
    _downloadedApkFile = null;
    _verifiedVersionCode = null;
    _status = UpdateStatus.downloading;
    _notify();

    File? partFile;
    File? targetFile;
    IOSink? sink;
    var sinkClosed = false;

    try {
      final dir = await _downloadDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      await _cleanupOldApks(dir);

      final safeVersion = info.versionName.replaceAll(RegExp(r'[/\\]'), '_');
      targetFile = File('${dir.path}/aura-$safeVersion.apk');
      partFile = File('${targetFile.path}.part');

      final request = http.Request('GET', info.apkUrl);
      final response = await _client
          .send(request)
          .timeout(_downloadChunkTimeout);
      if (response.statusCode != 200) {
        await response.stream.listen((_) {}).cancel();
        throw HttpException('HTTP ${response.statusCode} al descargar APK');
      }

      final totalBytes =
          (response.contentLength != null && response.contentLength! > 0)
          ? response.contentLength!
          : info.size;

      sink = partFile.openWrite();
      var received = 0;
      var lastNotifiedProgress = 0.0;

      await for (final chunk in response.stream.timeout(
        _downloadChunkTimeout,
      )) {
        if (_disposed) {
          await sink.close();
          sinkClosed = true;
          await _deleteFileQuietly(partFile);
          return;
        }
        if (chunk.isEmpty) continue;
        sink.add(chunk);
        received += chunk.length;

        if (totalBytes > 0) {
          final nextProgress = (received / totalBytes).clamp(0.0, 1.0);
          if (nextProgress - lastNotifiedProgress >= 0.01 - 1e-9 ||
              (nextProgress >= 1.0 && lastNotifiedProgress < 1.0)) {
            _progress = nextProgress;
            lastNotifiedProgress = nextProgress;
            _notify();
          }
        }
      }

      await sink.flush();
      await sink.close();
      sinkClosed = true;

      if (_disposed) {
        await _deleteFileQuietly(partFile);
        return;
      }

      await partFile.rename(targetFile.path);
    } catch (e) {
      if (!sinkClosed && sink != null) {
        try {
          await sink.close();
        } catch (closeError) {
          debugPrint('update: error cerrando descarga parcial ($closeError)');
        }
      }
      if (partFile != null) {
        await _deleteFileQuietly(partFile);
      }
      if (_disposed) return;

      debugPrint('update: error descargando actualización ($e)');
      _progress = 0.0;
      _errorMessage = downloadErrorMessage;
      _status = UpdateStatus.error;
      _notify();
      return;
    }

    if (_disposed) return;

    _status = UpdateStatus.verifying;
    _progress = 1.0;
    _notify();

    try {
      final actualSize = await targetFile.length();
      final actualHash = await _computeSha256(targetFile);
      if (_disposed) return;

      if (actualSize != info.size || actualHash != info.sha256) {
        debugPrint(
          'update: integridad inválida (tamaño $actualSize/${info.size}, '
          'sha256 $actualHash/${info.sha256})',
        );
        await _deleteFileQuietly(targetFile);
        _progress = 0.0;
        _errorMessage = integrityErrorMessage;
        _status = UpdateStatus.error;
        _notify();
        return;
      }
    } catch (e) {
      await _deleteFileQuietly(targetFile);
      if (_disposed) return;
      debugPrint('update: error verificando APK ($e)');
      _progress = 0.0;
      _errorMessage = integrityErrorMessage;
      _status = UpdateStatus.error;
      _notify();
      return;
    }

    _downloadedApkFile = targetFile;
    _verifiedVersionCode = info.versionCode;
    await _installVerifiedApk(targetFile);
  }

  /// Repite la instalación usando la APK ya verificada, o descarga si falta.
  Future<void> retryInstall() async {
    if (_disposed || _isBusy) return;
    final info = _available;
    if (info == null) return;

    final file = _downloadedApkFile;
    if (file != null &&
        _verifiedVersionCode == info.versionCode &&
        await file.exists()) {
      await _installVerifiedApk(file);
      return;
    }

    await downloadAndInstall();
  }

  /// Abre la pantalla de Android para permitir instalaciones desde Aura.
  Future<void> openInstallPermissionSettings() async {
    if (_disposed) return;
    try {
      await _platform.openInstallPermissionSettings();
    } catch (e) {
      debugPrint('update: error abriendo ajustes de permiso ($e)');
    }
  }

  /// Oculta el banner para la versión disponible actual y persiste la decisión.
  Future<void> dismissBanner() async {
    if (_disposed) return;
    final info = _available;
    if (info == null) return;
    if (_dismissedVersionCode == info.versionCode) return;

    _dismissedVersionCode = info.versionCode;
    _notify();
    await _saveState();
  }

  /// Activa o desactiva la búsqueda automática al iniciar y la persiste.
  Future<void> setAutoCheck(bool value) async {
    if (_disposed || _autoCheck == value) return;
    _autoCheck = value;
    _notify();
    await _saveState();
  }

  Future<void> _installVerifiedApk(File apkFile) async {
    try {
      final canInstall = await _platform.canInstallPackages();
      if (_disposed) return;

      if (!canInstall) {
        _errorMessage = null;
        _status = UpdateStatus.needsPermission;
        _notify();
        return;
      }

      _errorMessage = null;
      _status = UpdateStatus.installing;
      _notify();

      final result = await _platform.installApk(apkFile.path);
      if (_disposed) return;

      if (result == 'committed') {
        // Queda en `installing` hasta que Android notifique `onInstallStatus`.
        return;
      }
      if (result == 'needs_permission') {
        _status = UpdateStatus.needsPermission;
        _notify();
        return;
      }
      if (result.startsWith('error:')) {
        final detail = result.substring('error:'.length).trim();
        _errorMessage = detail.isEmpty
            ? 'No se pudo iniciar la instalación.'
            : detail;
        _status = UpdateStatus.error;
        _notify();
        return;
      }

      debugPrint('update: respuesta desconocida de installApk ($result)');
      _errorMessage = 'No se pudo iniciar la instalación.';
      _status = UpdateStatus.error;
      _notify();
    } catch (e) {
      if (_disposed) return;
      debugPrint('update: error llamando a installApk ($e)');
      _errorMessage = 'No se pudo iniciar la instalación.';
      _status = UpdateStatus.error;
      _notify();
    }
  }

  void _handleInstallStatus(String installStatus, String? message) {
    if (_disposed) return;

    switch (installStatus) {
      case 'cancelled':
        _errorMessage = null;
        _status = UpdateStatus.readyToInstall;
        _notify();
      case 'failure':
        final trimmed = message?.trim();
        _errorMessage = (trimmed != null && trimmed.isNotEmpty)
            ? trimmed
            : 'No se pudo completar la instalación.';
        _status = UpdateStatus.error;
        _notify();
      case 'success':
        _clearAvailableAndArtifact();
        _progress = 0.0;
        _errorMessage = null;
        _status = UpdateStatus.idle;
        _notify();
      default:
        debugPrint(
          'update: estado onInstallStatus desconocido: $installStatus ($message)',
        );
    }
  }

  void _clearAvailableAndArtifact() {
    _available = null;
    _downloadedApkFile = null;
    _verifiedVersionCode = null;
  }

  Future<String> _computeSha256(File file) async {
    final digestSink = _SingleDigestSink();
    final byteSink = sha256.startChunkedConversion(digestSink);
    await for (final chunk in file.openRead()) {
      byteSink.add(chunk);
    }
    byteSink.close();
    return digestSink.value.toString();
  }

  Future<void> _cleanupOldApks(Directory dir) async {
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (lower.endsWith('.apk') || lower.endsWith('.apk.part')) {
        await _deleteFileQuietly(entity);
      }
    }
  }

  Future<void> _deleteFileQuietly(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('update: no se pudo borrar ${file.path} ($e)');
    }
  }

  Future<void> _saveState() {
    // Serializa cada escritura para que dos cambios seguidos no compitan por el
    // mismo archivo temporal ni pierdan actualizaciones intermedias.
    final next = _writeChain.then((_) => _writeStateToDisk());
    _writeChain = next.catchError((Object e) {
      debugPrint('update_state: error en cola de escritura ($e)');
    });
    return next;
  }

  Future<void> _writeStateToDisk() async {
    File? tempFile;
    try {
      final dir = await _stateDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final targetFile = File('${dir.path}/$_stateFileName');
      tempFile = File('${dir.path}/$_stateTempFileName');

      final payload = <String, dynamic>{
        'autoCheck': _autoCheck,
        if (_lastCheck != null)
          'lastCheck': _lastCheck!.toUtc().toIso8601String(),
        if (_dismissedVersionCode != null)
          'dismissedVersionCode': _dismissedVersionCode,
      };

      await tempFile.writeAsString(jsonEncode(payload), flush: true);
      await tempFile.rename(targetFile.path);
    } catch (e) {
      debugPrint('update_state: error guardando estado en disco ($e)');
      if (tempFile != null) {
        await _deleteFileQuietly(tempFile);
      }
    }
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _platform.onInstallStatus = null;
    if (_ownsClient) {
      _client.close();
    }
    super.dispose();
  }
}
