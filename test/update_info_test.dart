import 'dart:convert';

import 'package:aura_music/models/update_info.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _validManifestMap({
  int schema = 1,
  String versionName = '1.2.0',
  int versionCode = 4,
  int? minSdk = 24,
  String? publishedAt = '2026-11-29',
  String apkUrl =
      'https://github.com/y0ner/aura_music/releases/download/v1.2.0/aura-music-v1.2.0-arm64.apk',
  String? sha256 =
      '5F5F164395293CF12AA6C8B5D89FBE8AB3941ADB5026E646699E1DD1C0203370',
  int size = 22063661,
  Map<String, dynamic>? notes = const {
    'es': ['Mejora en actualizaciones.'],
    'en': ['Update flow improvements.'],
  },
}) {
  final apk = <String, dynamic>{
    'url': apkUrl,
    'sha256': ?sha256,
    'size': size,
  };
  return <String, dynamic>{
    'schema': schema,
    'versionName': versionName,
    'versionCode': versionCode,
    'minSdk': ?minSdk,
    'publishedAt': ?publishedAt,
    'apk': apk,
    'notes': ?notes,
  };
}

void main() {
  group('UpdateInfo.tryParse', () {
    test('parsea un manifiesto válido y normaliza sha256 y notas', () {
      final info = UpdateInfo.tryParse(jsonEncode(_validManifestMap()));

      expect(info, isNotNull);
      expect(info!.versionName, '1.2.0');
      expect(info.versionCode, 4);
      expect(info.minSdk, 24);
      expect(info.publishedAt, DateTime(2026, 11, 29));
      expect(
        info.apkUrl,
        Uri.parse(
          'https://github.com/y0ner/aura_music/releases/download/v1.2.0/aura-music-v1.2.0-arm64.apk',
        ),
      );
      expect(
        info.sha256,
        '5f5f164395293cf12aa6c8b5d89fbe8ab3941adb5026e646699e1dd1c0203370',
      );
      expect(info.size, 22063661);
      expect(info.notesEs, ['Mejora en actualizaciones.']);
      expect(info.notesEn, ['Update flow improvements.']);
      expect(info.notesFor('es'), ['Mejora en actualizaciones.']);
      expect(info.notesFor('en'), ['Update flow improvements.']);
      expect(info.notesFor('en-US'), ['Update flow improvements.']);
      expect(info.notesFor('fr'), ['Mejora en actualizaciones.']);
    });

    test('rechaza schema distinto de 1', () {
      expect(
        UpdateInfo.tryParse(jsonEncode(_validManifestMap(schema: 2))),
        isNull,
      );

      final stringSchema = _validManifestMap()..['schema'] = '1';
      expect(UpdateInfo.tryParse(jsonEncode(stringSchema)), isNull);

      final missingSchema = _validManifestMap()..remove('schema');
      expect(UpdateInfo.tryParse(jsonEncode(missingSchema)), isNull);
    });

    test('rechaza cuando falta sha256 o tiene formato inválido', () {
      expect(
        UpdateInfo.tryParse(jsonEncode(_validManifestMap(sha256: null))),
        isNull,
      );
      expect(
        UpdateInfo.tryParse(jsonEncode(_validManifestMap(sha256: 'abc123'))),
        isNull,
      );
      expect(
        UpdateInfo.tryParse(
          jsonEncode(
            _validManifestMap(
              sha256:
                  'zzzz164395293cf12aa6c8b5d89fbe8ab3941adb5026e646699e1dd1c0203370',
            ),
          ),
        ),
        isNull,
      );
    });

    test('rechaza URL que no usa https', () {
      expect(
        UpdateInfo.tryParse(
          jsonEncode(
            _validManifestMap(
              apkUrl: 'http://github.com/y0ner/aura_music/releases/app.apk',
            ),
          ),
        ),
        isNull,
      );
      expect(
        UpdateInfo.tryParse(jsonEncode(_validManifestMap(apkUrl: 'https://'))),
        isNull,
      );
    });

    test('rechaza JSON malformado o sin campos obligatorios', () {
      expect(UpdateInfo.tryParse('{json roto'), isNull);
      expect(UpdateInfo.tryParse('[1, 2, 3]'), isNull);

      final noVersionName = _validManifestMap()..remove('versionName');
      expect(UpdateInfo.tryParse(jsonEncode(noVersionName)), isNull);

      final zeroVersionCode = _validManifestMap(versionCode: 0);
      expect(UpdateInfo.tryParse(jsonEncode(zeroVersionCode)), isNull);

      final noApk = _validManifestMap()..remove('apk');
      expect(UpdateInfo.tryParse(jsonEncode(noApk)), isNull);

      final zeroSize = _validManifestMap(size: 0);
      expect(UpdateInfo.tryParse(jsonEncode(zeroSize)), isNull);
    });

    test('acepta campos opcionales ausentes y usa español como respaldo', () {
      final info = UpdateInfo.tryParse(
        jsonEncode(
          _validManifestMap(
            minSdk: null,
            publishedAt: null,
            notes: {
              'es': ['Solo en español.'],
            },
          ),
        ),
      );

      expect(info, isNotNull);
      expect(info!.minSdk, 1);
      expect(info.publishedAt, isNull);
      expect(info.notesFor('en'), ['Solo en español.']);
    });
  });
}
