# Brief U3 · Publicar una versión: `version.json`, script y web

- **Rama:** `feat/actualizaciones-publicar` · **Worktree:** `~/Desktop/Projects/worktrees/aura-act-publicar` · **Base:** `integracion/actualizaciones`
- **Lee primero:** `AGENTS.md`, la especificación `docs/actualizaciones/README.md` (secciones `version.json` y «Publicar una versión»), `run.sh`, `website/index.html` y `website/vercel.json`.
- **Objetivo:** que sacar una versión sea un solo comando que deje consistentes la APK firmada, la release de GitHub y el `version.json` que leen las apps instaladas, y que la web muestre siempre los datos de la última versión.

## Contexto

- **Versión actual:** `1.0.0+1` en `pubspec.yaml`. Release existente: `v1.0.0`, con la APK `aura-music-v1.0.0-arm64.apk`.
  - SHA-256 del archivo: `5f5f164395293cf12aa6c8b5d89fbe8ab3941adb5026e646699e1dd1c0203370`
  - tamaño: 22063661 bytes
  - publicada el 2026-11-27
- **Notas de la versión:** ya existen por `versionCode` en `fastlane/metadata/android/es-ES/changelogs/1.txt` y `en-US/changelogs/1.txt`. Una línea por novedad; las que empiezan con `- ` o `• ` se limpian.
- **Firma:** `android/key.properties` (fuera de git). El SHA-256 del certificado oficial está en la especificación.
- **La web** (`website/index.html`) tiene la versión, la fecha, el tamaño y la huella **escritos a mano** en la ficha de descarga (`#descargar`) y en el héroe.
- **Herramientas en el PC del jefe:** `flutter`, `gh`, `vercel`, `python3`, `sha256sum`, `apksigner` (`~/Android/Sdk/build-tools/*/apksigner`).
- **Tú no tienes red ni puedes ejecutar el script:** solo `flutter analyze --no-pub` y `bash -n` para revisar la sintaxis.

## Archivos permitidos

- `tool/publicar_version.sh` (**nuevo**)
- `tool/version_json.dart` (**nuevo**): generador puro, fácil de probar
- `test/version_json_test.dart` (**nuevo**)
- `website/version.json` (**nuevo**, para la 1.0.0)
- `website/vercel.json` (cabeceras de `version.json`)
- `website/index.html` (solo el JavaScript y los `id` de la ficha de descarga y del héroe)
- `docs/actualizaciones/PUBLICAR.md` (**nuevo**)

## Qué hacer

1. **`tool/version_json.dart`:**
   - `String buildVersionJson({required String versionName, required int versionCode, required int minSdk, required String publishedAt, required String apkUrl, required String sha256, required int size, required List<String> notesEs, required List<String> notesEn})`: produce exactamente el formato de la especificación (`schema: 1`, JSON con sangría de 2 espacios y salto de línea final). Valida `https`, el SHA de 64 caracteres hexadecimales y `size` > 0 (lanza `ArgumentError`).
   - `List<String> parseChangelog(String text)`: líneas no vacías, sin `- ` ni `• ` al inicio.
   - `main(List<String> args)`: recibe `--name`, `--code`, `--min-sdk`, `--date`, `--url`, `--sha256`, `--size`, `--notes-es <archivo>` y `--notes-en <archivo>`, e imprime el JSON. Ejecutable con `dart run tool/version_json.dart …`.
2. **`website/version.json`:** el de la 1.0.0 con los datos reales de arriba. Notas sacadas de `changelogs/1.txt`, aplicando `parseChangelog` mentalmente al contenido real.
3. **`website/vercel.json`:** añade para `/version.json` las cabeceras `Cache-Control: public, max-age=300, must-revalidate` y `Access-Control-Allow-Origin: *`. Conserva las de `/img/`.
4. **`website/index.html`:** un `fetch('/version.json')` que, si responde bien, rellena la versión, la fecha (según el idioma activo), el tamaño en MB, el enlace de descarga (`apk.url`) y el SHA-256 del **archivo** (debajo de la huella del certificado, con el rótulo «SHA-256 del archivo» / «File SHA-256»). Si falla, se queda el contenido escrito a mano. No cambies el diseño.
5. **`tool/publicar_version.sh`** (`set -euo pipefail`, mensajes en español). Pasos:
   1. **Comprobaciones:** árbol limpio, rama `main` y tag `v<name>` inexistente en el remoto.
   2. **Versión:** lee `name+code` de `pubspec.yaml`. Exige que existan las notas en `fastlane/.../changelogs/<code>.txt` (es y en).
   3. **Compilación:** `flutter build apk --release --target-platform android-arm64`. Verifica con `apksigner` que el SHA-256 del certificado sea el oficial (aborta si no). Copia a `dist/aura-music-v<name>-arm64.apk`; añade `dist/` a `.gitignore` si no está, con un commit propio del script.
   4. **Release:** `sha256sum` y tamaño. `gh release create v<name> <apk> --target main --title "Aura Music <name>" --notes-file <notas generadas> --latest`. Las notas siguen el formato de la release v1.0.0: tómalo de `docs/actualizaciones/PUBLICAR.md`, que escribes tú.
   5. **Verificación de la release:** que `https://github.com/y0ner/aura_music/releases/download/v<name>/<apk>` responda 200 (`curl -sIL`).
   6. **`version.json` y web:** solo entonces genera `website/version.json` con `dart run tool/version_json.dart`, hace commit (`chore(release): version.json <name>`) y push a `main`, y despliega con `(cd website && vercel deploy --prod --yes)`.
   7. **Verificación final:** que `https://aura-musica.vercel.app/version.json` devuelva el `versionCode` nuevo.

   Opción `--dry-run`: hace todo salvo crear la release, el push y el despliegue, e imprime lo que haría.
6. **`docs/actualizaciones/PUBLICAR.md`:** cómo sacar una versión en 5 pasos (subir la versión, escribir los changelogs, correr el script, verificar en el teléfono, actualizar el CHANGELOG), la plantilla de notas de la release y qué hacer si algo falla a mitad (p. ej. la release existe pero la web no se desplegó: volver a correr solo el último paso).

## Criterios de aceptación

- [ ] `test/version_json_test.dart` cubre:
  - el JSON de la 1.0.0 es idéntico al de `website/version.json` (léelo en la prueba);
  - URL `http` → `ArgumentError`;
  - SHA corto → `ArgumentError`;
  - `parseChangelog` con viñetas y líneas vacías.
- [ ] `bash -n tool/publicar_version.sh` sin errores.
- [ ] `grep -n "/home/" tool/publicar_version.sh` sin resultados (usa `$HOME`).
- [ ] `flutter analyze --no-pub` sin problemas.

## Qué probará el humano

Nada por ahora: el jefe corre `--dry-run` y, cuando se publique la 1.1.0, el script completo.
