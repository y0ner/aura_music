import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef InstallStatusCallback = void Function(String status, String? message);

/// Contrato con la plataforma nativa para consultar la firma/versión instalada
/// y delegar la instalación de la APK descargada.
abstract class UpdatePlatform {
  Future<int> getVersionCode();
  Future<String> getVersionName();
  Future<int> getSdkInt();
  Future<bool> isOfficialBuild();
  Future<bool> canInstallPackages();
  Future<void> openInstallPermissionSettings();
  Future<String> installApk(String path);

  set onInstallStatus(InstallStatusCallback? callback);
}

/// Implementación sobre el `MethodChannel('aura/update')` definido en Android.
///
/// Fuera de Android, `isOfficialBuild` devuelve `false` y ninguno de los demás
/// métodos invoca al canal.
class MethodChannelUpdatePlatform implements UpdatePlatform {
  static const String channelName = 'aura/update';

  final MethodChannel _channel;
  final bool _isAndroid;
  InstallStatusCallback? _onInstallStatus;

  MethodChannelUpdatePlatform({
    MethodChannel? channel,
    bool? isAndroid,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _isAndroid = isAndroid ?? Platform.isAndroid {
    if (_isAndroid) {
      _channel.setMethodCallHandler(_handleMethodCall);
    }
  }

  @override
  set onInstallStatus(InstallStatusCallback? callback) {
    _onInstallStatus = callback;
  }

  @override
  Future<int> getVersionCode() async {
    if (!_isAndroid) return 0;
    return await _channel.invokeMethod<int>('getVersionCode') ?? 0;
  }

  @override
  Future<String> getVersionName() async {
    if (!_isAndroid) return '';
    return await _channel.invokeMethod<String>('getVersionName') ?? '';
  }

  @override
  Future<int> getSdkInt() async {
    if (!_isAndroid) return 0;
    return await _channel.invokeMethod<int>('getSdkInt') ?? 0;
  }

  @override
  Future<bool> isOfficialBuild() async {
    if (!_isAndroid) return false;
    return await _channel.invokeMethod<bool>('isOfficialBuild') ?? false;
  }

  @override
  Future<bool> canInstallPackages() async {
    if (!_isAndroid) return false;
    return await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    if (!_isAndroid) return;
    await _channel.invokeMethod<void>('openInstallPermissionSettings');
  }

  @override
  Future<String> installApk(String path) async {
    if (!_isAndroid) return 'error:Solo disponible en Android';
    return await _channel.invokeMethod<String>(
          'installApk',
          <String, Object?>{'path': path},
        ) ??
        'error:Respuesta vacía del instalador';
  }

  Future<void> _handleMethodCall(MethodCall call) async {
    if (call.method != 'onInstallStatus') return;
    final args = call.arguments;
    if (args is! Map) {
      debugPrint('aura/update: argumentos inválidos en onInstallStatus');
      return;
    }
    final status = args['status'];
    if (status is! String || status.isEmpty) {
      debugPrint('aura/update: estado inválido en onInstallStatus ($status)');
      return;
    }
    final rawMessage = args['message'];
    final message = rawMessage is String ? rawMessage : rawMessage?.toString();
    _onInstallStatus?.call(status, message);
  }
}
