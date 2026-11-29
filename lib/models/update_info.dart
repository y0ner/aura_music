import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Metadatos de una versión remota publicados en `version.json`.
class UpdateInfo {
  static final RegExp _sha256Regex = RegExp(r'^[0-9a-f]{64}$');

  final String versionName;
  final int versionCode;
  final int minSdk;
  final DateTime? publishedAt;
  final Uri apkUrl;
  final String sha256;
  final int size;
  final List<String> notesEs;
  final List<String> notesEn;

  const UpdateInfo({
    required this.versionName,
    required this.versionCode,
    this.minSdk = 1,
    this.publishedAt,
    required this.apkUrl,
    required this.sha256,
    required this.size,
    this.notesEs = const <String>[],
    this.notesEn = const <String>[],
  });

  /// Parsea y valida el JSON del manifiesto remoto según la especificación.
  ///
  /// Devuelve `null` y registra el motivo con `debugPrint` si el esquema es
  /// distinto de 1, faltan campos obligatorios, la URL no es `https` o el
  /// `sha256` no tiene 64 dígitos hexadecimales.
  static UpdateInfo? tryParse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (e) {
      debugPrint('update: JSON de manifiesto inválido ($e)');
      return null;
    }

    if (decoded is! Map) {
      debugPrint('update: el manifiesto debe ser un objeto JSON');
      return null;
    }

    final schema = decoded['schema'];
    if (schema is! int || schema != 1) {
      debugPrint('update: esquema no soportado ($schema)');
      return null;
    }

    final rawVersionName = decoded['versionName'];
    if (rawVersionName is! String || rawVersionName.trim().isEmpty) {
      debugPrint('update: falta versionName válido en el manifiesto');
      return null;
    }

    final versionCode = decoded['versionCode'];
    if (versionCode is! int || versionCode <= 0) {
      debugPrint('update: falta versionCode válido en el manifiesto');
      return null;
    }

    final rawMinSdk = decoded['minSdk'];
    final int minSdk;
    if (rawMinSdk == null) {
      minSdk = 1;
    } else if (rawMinSdk is int && rawMinSdk > 0) {
      minSdk = rawMinSdk;
    } else {
      debugPrint('update: minSdk inválido ($rawMinSdk)');
      return null;
    }

    DateTime? publishedAt;
    final rawPublishedAt = decoded['publishedAt'];
    if (rawPublishedAt != null) {
      if (rawPublishedAt is String && rawPublishedAt.trim().isNotEmpty) {
        publishedAt = DateTime.tryParse(rawPublishedAt.trim());
        if (publishedAt == null) {
          debugPrint('update: publishedAt inválido ($rawPublishedAt)');
        }
      } else {
        debugPrint('update: publishedAt con formato inesperado');
      }
    }

    final rawApk = decoded['apk'];
    if (rawApk is! Map) {
      debugPrint('update: falta la sección apk en el manifiesto');
      return null;
    }

    final rawUrl = rawApk['url'];
    if (rawUrl is! String || rawUrl.trim().isEmpty) {
      debugPrint('update: falta apk.url en el manifiesto');
      return null;
    }
    final apkUrl = Uri.tryParse(rawUrl.trim());
    if (apkUrl == null ||
        apkUrl.scheme != 'https' ||
        apkUrl.host.isEmpty) {
      debugPrint('update: apk.url debe usar https y tener host válido ($rawUrl)');
      return null;
    }

    final rawSha256 = rawApk['sha256'];
    if (rawSha256 is! String) {
      debugPrint('update: falta apk.sha256 en el manifiesto');
      return null;
    }
    final sha256 = rawSha256.trim().toLowerCase();
    if (!_sha256Regex.hasMatch(sha256)) {
      debugPrint('update: apk.sha256 inválido (se esperan 64 hex)');
      return null;
    }

    final size = rawApk['size'];
    if (size is! int || size <= 0) {
      debugPrint('update: falta apk.size válido en el manifiesto');
      return null;
    }

    final rawNotes = decoded['notes'];
    final Map? notesMap = rawNotes is Map ? rawNotes : null;

    return UpdateInfo(
      versionName: rawVersionName.trim(),
      versionCode: versionCode,
      minSdk: minSdk,
      publishedAt: publishedAt,
      apkUrl: apkUrl,
      sha256: sha256,
      size: size,
      notesEs: _extractNotes(notesMap?['es']),
      notesEn: _extractNotes(notesMap?['en']),
    );
  }

  /// Devuelve las notas de la versión en [languageCode], o en español por defecto.
  List<String> notesFor(String languageCode) {
    final normalized = languageCode.trim().toLowerCase();
    if (normalized == 'en' ||
        normalized.startsWith('en_') ||
        normalized.startsWith('en-')) {
      return notesEn.isNotEmpty ? notesEn : notesEs;
    }
    return notesEs.isNotEmpty ? notesEs : notesEn;
  }

  static List<String> _extractNotes(Object? rawList) {
    if (rawList is! List) return const <String>[];
    return List<String>.unmodifiable(
      rawList
          .whereType<String>()
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty),
    );
  }
}
