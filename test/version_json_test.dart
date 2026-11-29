import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/version_json.dart';

void main() {
  const validSha =
      '5f5f164395293cf12aa6c8b5d89fbe8ab3941adb5026e646699e1dd1c0203370';
  const validUrl =
      'https://github.com/y0ner/aura_music/releases/download/v1.0.0/aura-music-v1.0.0-arm64.apk';

  group('buildVersionJson', () {
    test('el JSON de la 1.0.0 es idéntico al de website/version.json', () {
      final expected = File('website/version.json').readAsStringSync();
      final notesEs = parseChangelog(
        File('fastlane/metadata/android/es-ES/changelogs/1.txt')
            .readAsStringSync(),
      );
      final notesEn = parseChangelog(
        File('fastlane/metadata/android/en-US/changelogs/1.txt')
            .readAsStringSync(),
      );

      final actual = buildVersionJson(
        versionName: '1.0.0',
        versionCode: 1,
        minSdk: 24,
        publishedAt: '2026-11-27',
        apkUrl: validUrl,
        sha256: validSha,
        size: 22063661,
        notesEs: notesEs,
        notesEn: notesEn,
      );

      expect(actual, expected);
      final decoded = jsonDecode(actual) as Map<String, dynamic>;
      expect(decoded['schema'], 1);
      expect(decoded['versionCode'], 1);
    });

    test('rechaza URL http con ArgumentError', () {
      expect(
        () => buildVersionJson(
          versionName: '1.0.0',
          versionCode: 1,
          minSdk: 24,
          publishedAt: '2026-11-27',
          apkUrl:
              'http://github.com/y0ner/aura_music/releases/download/v1.0.0/aura-music-v1.0.0-arm64.apk',
          sha256: validSha,
          size: 22063661,
          notesEs: const ['Nota'],
          notesEn: const ['Note'],
        ),
        throwsArgumentError,
      );
    });

    test('rechaza SHA corto o inválido con ArgumentError', () {
      expect(
        () => buildVersionJson(
          versionName: '1.0.0',
          versionCode: 1,
          minSdk: 24,
          publishedAt: '2026-11-27',
          apkUrl: validUrl,
          sha256: '5f5f1643',
          size: 22063661,
          notesEs: const ['Nota'],
          notesEn: const ['Note'],
        ),
        throwsArgumentError,
      );

      expect(
        () => buildVersionJson(
          versionName: '1.0.0',
          versionCode: 1,
          minSdk: 24,
          publishedAt: '2026-11-27',
          apkUrl: validUrl,
          sha256: 'z' * 64,
          size: 22063661,
          notesEs: const ['Nota'],
          notesEn: const ['Note'],
        ),
        throwsArgumentError,
      );
    });

    test('rechaza tamaño menor o igual a cero con ArgumentError', () {
      expect(
        () => buildVersionJson(
          versionName: '1.0.0',
          versionCode: 1,
          minSdk: 24,
          publishedAt: '2026-11-27',
          apkUrl: validUrl,
          sha256: validSha,
          size: 0,
          notesEs: const ['Nota'],
          notesEn: const ['Note'],
        ),
        throwsArgumentError,
      );
    });

    test('normaliza el SHA-256 a minúsculas', () {
      final jsonText = buildVersionJson(
        versionName: '1.1.0',
        versionCode: 2,
        minSdk: 24,
        publishedAt: '2026-12-01',
        apkUrl: validUrl,
        sha256: validSha.toUpperCase(),
        size: 123456,
        notesEs: const ['Mejora'],
        notesEn: const ['Improvement'],
      );
      final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
      final apk = decoded['apk'] as Map<String, dynamic>;
      expect(apk['sha256'], validSha);
    });
  });

  group('parseChangelog', () {
    test('limpia viñetas y omite líneas vacías', () {
      const raw = '\n'
          '   \r\n'
          '- Primera novedad\r\n'
          '• Segunda novedad\n'
          '  -  Tercera con sangría  \n'
          '  • Cuarta con punto\n'
          '-\n'
          '•\n'
          'Línea sin viñeta\n'
          '\n';

      expect(parseChangelog(raw), <String>[
        'Primera novedad',
        'Segunda novedad',
        'Tercera con sangría',
        'Cuarta con punto',
        'Línea sin viñeta',
      ]);
    });

    test('omite el encabezado «Aura Music X.Y.Z:» del changelog de tienda', () {
      expect(parseChangelog('Aura Music 1.1.0:\n- Novedad'), ['Novedad']);
    });
  });
}
