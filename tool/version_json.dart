import 'dart:convert';
import 'dart:io';

/// Limpia las líneas de un changelog de Fastlane para exportarlas en `version.json`.
///
/// Conserva solo líneas no vacías y elimina viñetas iniciales (`- ` o `• `).
List<String> parseChangelog(String text) {
  final notes = <String>[];
  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    var line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('- ') || line.startsWith('• ')) {
      line = line.substring(2).trimLeft();
    } else if (line == '-' || line == '•') {
      continue;
    }
    // «Aura Music 1.1.0:» es el encabezado del changelog de tienda, no una
    // novedad: la hoja de actualización ya muestra la versión como título.
    if (line.isNotEmpty && !line.endsWith(':')) {
      notes.add(line);
    }
  }
  return notes;
}

/// Genera el contenido JSON de `website/version.json` con sangría de 2 espacios
/// y salto de línea final según el esquema 1 de actualizaciones de Aura.
///
/// Lanza [ArgumentError] si [apkUrl] no usa `https`, si [sha256] no tiene
/// exactamente 64 caracteres hexadecimales, si [size] no es mayor que cero o
/// si falta algún campo obligatorio.
String buildVersionJson({
  required String versionName,
  required int versionCode,
  required int minSdk,
  required String publishedAt,
  required String apkUrl,
  required String sha256,
  required int size,
  required List<String> notesEs,
  required List<String> notesEn,
}) {
  final cleanVersion = versionName.trim();
  if (cleanVersion.isEmpty) {
    throw ArgumentError.value(
      versionName,
      'versionName',
      'El nombre de versión no puede estar vacío.',
    );
  }
  if (versionCode <= 0) {
    throw ArgumentError.value(
      versionCode,
      'versionCode',
      'El versionCode debe ser mayor que cero.',
    );
  }
  if (minSdk <= 0) {
    throw ArgumentError.value(
      minSdk,
      'minSdk',
      'El minSdk debe ser mayor que cero.',
    );
  }
  final cleanDate = publishedAt.trim();
  if (cleanDate.isEmpty || DateTime.tryParse(cleanDate) == null) {
    throw ArgumentError.value(
      publishedAt,
      'publishedAt',
      'La fecha de publicación debe tener formato ISO (YYYY-MM-DD).',
    );
  }

  final uri = Uri.tryParse(apkUrl.trim());
  if (uri == null ||
      uri.scheme.toLowerCase() != 'https' ||
      uri.host.isEmpty) {
    throw ArgumentError.value(
      apkUrl,
      'apkUrl',
      'La URL de la APK debe usar https y tener un host válido.',
    );
  }

  final normalizedSha = sha256.trim().toLowerCase();
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalizedSha)) {
    throw ArgumentError.value(
      sha256,
      'sha256',
      'El SHA-256 debe tener exactamente 64 caracteres hexadecimales.',
    );
  }

  if (size <= 0) {
    throw ArgumentError.value(
      size,
      'size',
      'El tamaño de la APK en bytes debe ser mayor que cero.',
    );
  }

  final payload = <String, Object?>{
    'schema': 1,
    'versionName': cleanVersion,
    'versionCode': versionCode,
    'minSdk': minSdk,
    'publishedAt': cleanDate,
    'apk': <String, Object?>{
      'url': uri.toString(),
      'sha256': normalizedSha,
      'size': size,
    },
    'notes': <String, Object?>{
      'es': notesEs,
      'en': notesEn,
    },
  };

  const encoder = JsonEncoder.withIndent('  ');
  return '${encoder.convert(payload)}\n';
}

const _usage = '''
Uso: dart run tool/version_json.dart [opciones]

Opciones obligatorias:
  --name <versión>        Nombre de versión (ej. 1.0.0)
  --code <entero>         versionCode de Android (ej. 1)
  --min-sdk <entero>      SDK mínimo de Android (ej. 24)
  --date <YYYY-MM-DD>     Fecha de publicación
  --url <https://...>     URL directa de la APK en GitHub Releases
  --sha256 <hex>          SHA-256 del archivo APK (64 caracteres hex)
  --size <bytes>          Tamaño del archivo APK en bytes
  --notes-es <archivo>    Archivo de notas en español
  --notes-en <archivo>    Archivo de notas en inglés
''';

Map<String, String> _parseCliArgs(List<String> args) {
  const knownFlags = <String>{
    '--name',
    '--code',
    '--min-sdk',
    '--date',
    '--url',
    '--sha256',
    '--size',
    '--notes-es',
    '--notes-en',
  };
  final values = <String, String>{};

  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--help' || arg == '-h') {
      throw const _HelpRequested();
    }

    final eqIndex = arg.indexOf('=');
    final flag = eqIndex == -1 ? arg : arg.substring(0, eqIndex);
    if (!knownFlags.contains(flag)) {
      throw FormatException('Opción desconocida: $flag');
    }

    final String value;
    if (eqIndex != -1) {
      value = arg.substring(eqIndex + 1);
    } else {
      if (i + 1 >= args.length) {
        throw FormatException('Falta el valor para $flag');
      }
      value = args[++i];
    }
    values[flag] = value;
  }

  for (final flag in knownFlags) {
    if (!values.containsKey(flag) || values[flag]!.trim().isEmpty) {
      throw FormatException('Falta la opción obligatoria: $flag');
    }
  }
  return values;
}

int _parseRequiredInt(String raw, String flag) {
  final parsed = int.tryParse(raw.trim());
  if (parsed == null) {
    throw FormatException('El valor de $flag debe ser un número entero: $raw');
  }
  return parsed;
}

List<String> _readNotesFile(String path, String flag) {
  final file = File(path);
  if (!file.existsSync()) {
    throw FileSystemException(
      'No se encontró el archivo indicado en $flag',
      path,
    );
  }
  return parseChangelog(file.readAsStringSync());
}

class _HelpRequested implements Exception {
  const _HelpRequested();
}

void main(List<String> args) {
  try {
    final values = _parseCliArgs(args);
    final jsonOutput = buildVersionJson(
      versionName: values['--name']!,
      versionCode: _parseRequiredInt(values['--code']!, '--code'),
      minSdk: _parseRequiredInt(values['--min-sdk']!, '--min-sdk'),
      publishedAt: values['--date']!,
      apkUrl: values['--url']!,
      sha256: values['--sha256']!,
      size: _parseRequiredInt(values['--size']!, '--size'),
      notesEs: _readNotesFile(values['--notes-es']!, '--notes-es'),
      notesEn: _readNotesFile(values['--notes-en']!, '--notes-en'),
    );
    stdout.write(jsonOutput);
  } on _HelpRequested {
    stdout.write(_usage);
  } on Object catch (error) {
    stderr.writeln('Error: $error');
    stderr.write(_usage);
    exitCode = 1;
  }
}
