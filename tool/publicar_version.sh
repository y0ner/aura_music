#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────
# Aura Music · Publicación automática de una versión
# Uso:
#   ./tool/publicar_version.sh            Publica la versión de pubspec.yaml
#   ./tool/publicar_version.sh --dry-run  Simula sin crear release, push ni despliegue
# ─────────────────────────────────────────────────────────────
set -euo pipefail

cd "$(dirname "$0")/.."

# Configurar herramientas igual que en run.sh (sin rutas personales fijas).
if [ -d "/usr/lib/jvm/java-17-openjdk-amd64" ]; then
  export JAVA_HOME="/usr/lib/jvm/java-17-openjdk-amd64"
elif [ -d "/usr/lib/jvm/java-21-openjdk-amd64" ]; then
  export JAVA_HOME="/usr/lib/jvm/java-21-openjdk-amd64"
else
  export JAVA_HOME="${JAVA_HOME:-$HOME/.local/share/flatpak/app/com.google.AndroidStudio/current/active/files/extra/jbr}"
fi

export ANDROID_HOME="${ANDROID_HOME:-$HOME/Android/Sdk}"
export PATH="$JAVA_HOME/bin:$HOME/flutter/bin:$ANDROID_HOME/platform-tools:$PATH"

REPO_SLUG="y0ner/aura_music"
SITE_URL="https://aura-musica.vercel.app"
MIN_SDK=24
OFFICIAL_CERT_SHA256="A779B55E1E053BA613A0A224A618EF619DBDA06276265B3ACB8878540EF439D8"

DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --dry-run)
      DRY_RUN=true
      ;;
    -h|--help)
      cat <<'EOF'
Uso: ./tool/publicar_version.sh [--dry-run]

Publica una versión de Aura Music:
  1. Comprueba árbol limpio, rama main y tag remoto inexistente.
  2. Lee versionName+versionCode de pubspec.yaml y los changelogs es-ES / en-US.
  3. Compila la APK arm64, verifica el certificado oficial con apksigner y copia a dist/.
  4. Crea la release en GitHub con el SHA-256 y tamaño reales.
  5. Comprueba que la URL de la APK responda HTTP 200.
  6. Genera website/version.json, hace commit + push a main y despliega en Vercel.
  7. Verifica que https://aura-musica.vercel.app/version.json devuelva el versionCode nuevo.

Opciones:
  --dry-run  Ejecuta compilación, verificación de firma y generación local sin
             modificar git ni publicar release, push o despliegue.
EOF
      exit 0
      ;;
    *)
      echo "Error: opción desconocida '$arg'. Usa --help para ver las opciones." >&2
      exit 1
      ;;
  esac
done

TMP_NOTES=""
TMP_JSON=""
cleanup() {
  [ -n "$TMP_NOTES" ] && rm -f "$TMP_NOTES"
  [ -n "$TMP_JSON" ] && rm -f "$TMP_JSON"
}
trap cleanup EXIT

require_cmd() {
  local cmd="$1"
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: falta la herramienta requerida '$cmd' en el PATH." >&2
    exit 1
  fi
}

find_apksigner() {
  local candidate=""
  candidate="$(ls -1 "$ANDROID_HOME"/build-tools/*/apksigner 2>/dev/null | sort -V | tail -n 1 || true)"
  if [ -n "$candidate" ] && [ -x "$candidate" ]; then
    printf '%s\n' "$candidate"
    return 0
  fi
  if command -v apksigner >/dev/null 2>&1; then
    command -v apksigner
    return 0
  fi
  return 1
}

echo "▶ [1/7] Comprobando herramientas y estado del repositorio..."
require_cmd git
require_cmd flutter
require_cmd dart
require_cmd python3
require_cmd sha256sum
require_cmd curl
if [ "$DRY_RUN" = false ]; then
  require_cmd gh
  require_cmd vercel
fi

APKSIGNER_BIN="$(find_apksigner || true)"
if [ -z "$APKSIGNER_BIN" ]; then
  echo "Error: no se encontró apksigner en '$ANDROID_HOME/build-tools/*/apksigner' ni en el PATH." >&2
  exit 1
fi

if [ -n "$(git status --porcelain)" ]; then
  if [ "$DRY_RUN" = true ]; then
    echo "⚠ [dry-run] El árbol de trabajo tiene cambios sin confirmar (en ejecución real abortaría)."
  else
    echo "Error: el árbol de trabajo no está limpio. Haz commit o descarta tus cambios antes de publicar." >&2
    exit 1
  fi
fi

CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
if [ "$CURRENT_BRANCH" != "main" ]; then
  if [ "$DRY_RUN" = true ]; then
    echo "⚠ [dry-run] Estás en la rama '$CURRENT_BRANCH' (en ejecución real se exige 'main')."
  else
    echo "Error: debes estar en la rama 'main' para publicar (rama actual: '$CURRENT_BRANCH')." >&2
    exit 1
  fi
fi

echo "▶ [2/7] Leyendo versión desde pubspec.yaml y changelogs..."
VERSION_LINE="$(grep -E '^version:[[:space:]]*' pubspec.yaml | head -n 1 || true)"
RAW_VERSION="$(printf '%s' "$VERSION_LINE" | sed -E 's/^version:[[:space:]]*([^[:space:]#]+).*/\1/')"
if [[ ! "$RAW_VERSION" =~ ^([0-9]+\.[0-9]+\.[0-9]+[^+]*)\+([0-9]+)$ ]]; then
  echo "Error: formato de versión inválido en pubspec.yaml: '$RAW_VERSION'." >&2
  exit 1
fi
VERSION_NAME="${BASH_REMATCH[1]}"
VERSION_CODE="${BASH_REMATCH[2]}"
TAG_NAME="v${VERSION_NAME}"

NOTES_ES="fastlane/metadata/android/es-ES/changelogs/${VERSION_CODE}.txt"
NOTES_EN="fastlane/metadata/android/en-US/changelogs/${VERSION_CODE}.txt"
if [ ! -s "$NOTES_ES" ]; then
  echo "Error: falta o está vacío el changelog en español: $NOTES_ES" >&2
  exit 1
fi
if [ ! -s "$NOTES_EN" ]; then
  echo "Error: falta o está vacío el changelog en inglés: $NOTES_EN" >&2
  exit 1
fi

echo "   Versión detectada: $VERSION_NAME (versionCode $VERSION_CODE, tag $TAG_NAME)"

if git rev-parse -q --verify "refs/tags/${TAG_NAME}" >/dev/null 2>&1; then
  if [ "$DRY_RUN" = true ]; then
    echo "⚠ [dry-run] El tag local '$TAG_NAME' ya existe (en ejecución real abortaría)."
  else
    echo "Error: el tag '$TAG_NAME' ya existe localmente." >&2
    exit 1
  fi
fi

REMOTE_TAG_OUT=""
if REMOTE_TAG_OUT="$(git ls-remote --tags origin "refs/tags/${TAG_NAME}" 2>/dev/null)"; then
  if [ -n "$REMOTE_TAG_OUT" ]; then
    if [ "$DRY_RUN" = true ]; then
      echo "⚠ [dry-run] El tag '$TAG_NAME' ya existe en el remoto (en ejecución real abortaría)."
    else
      echo "Error: el tag '$TAG_NAME' ya existe en el remoto origin." >&2
      exit 1
    fi
  fi
else
  if [ "$DRY_RUN" = true ]; then
    echo "⚠ [dry-run] No se pudo consultar el remoto para comprobar el tag '$TAG_NAME'."
  else
    echo "Error: no se pudo consultar el remoto origin para verificar el tag '$TAG_NAME'." >&2
    exit 1
  fi
fi

echo "▶ [3/7] Compilando APK release (android-arm64) y verificando firma oficial..."
flutter build apk --release --target-platform android-arm64

BUILT_APK="build/app/outputs/flutter-apk/app-release.apk"
if [ ! -f "$BUILT_APK" ]; then
  echo "Error: no se encontró la APK compilada en '$BUILT_APK'." >&2
  exit 1
fi

CERT_INFO="$("$APKSIGNER_BIN" verify --print-certs "$BUILT_APK")"
CERT_SHA256="$(printf '%s\n' "$CERT_INFO" | grep -i 'SHA-256 digest:' | head -n 1 | awk -F: '{print $NF}' | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]')"
if [ "$CERT_SHA256" != "$OFFICIAL_CERT_SHA256" ]; then
  echo "Error: el certificado de firma ($CERT_SHA256) no coincide con el oficial ($OFFICIAL_CERT_SHA256)." >&2
  echo "Revisa android/key.properties antes de publicar." >&2
  exit 1
fi
echo "   Firma oficial verificada: $CERT_SHA256"

APK_FILENAME="aura-music-v${VERSION_NAME}-arm64.apk"
DIST_APK="dist/${APK_FILENAME}"
APK_URL="https://github.com/${REPO_SLUG}/releases/download/${TAG_NAME}/${APK_FILENAME}"

if [ "$DRY_RUN" = true ]; then
  if ! grep -Eq '^/?dist/?[[:space:]]*$' .gitignore; then
    echo "   [dry-run] Añadiría 'dist/' a .gitignore en un commit propio."
  fi
  echo "   [dry-run] Copiaría $BUILT_APK a $DIST_APK"
  APK_SOURCE="$BUILT_APK"
else
  if ! grep -Eq '^/?dist/?[[:space:]]*$' .gitignore; then
    python3 - <<'PY'
from pathlib import Path
p = Path(".gitignore")
text = p.read_text(encoding="utf-8")
if text and not text.endswith("\n"):
    text += "\n"
text += "\n# APKs de publicación locales\ndist/\n"
p.write_text(text, encoding="utf-8")
PY
    git add .gitignore
    git commit -m "chore: ignora carpeta dist de APKs de publicación"
    echo "   Añadido dist/ a .gitignore con su propio commit."
  fi
  mkdir -p dist
  cp "$BUILT_APK" "$DIST_APK"
  APK_SOURCE="$DIST_APK"
fi

echo "▶ [4/7] Calculando SHA-256, tamaño y preparando release de GitHub..."
APK_SHA256="$(sha256sum "$APK_SOURCE" | awk '{print $1}')"
APK_SIZE="$(wc -c < "$APK_SOURCE" | tr -d '[:space:]')"
PUBLISHED_AT="$(date +%Y-%m-%d)"

TMP_NOTES="$(mktemp)"
python3 - "$VERSION_NAME" "$APK_FILENAME" "$APK_URL" "$APK_SHA256" "$APK_SIZE" "$NOTES_EN" "$NOTES_ES" "$TMP_NOTES" "$OFFICIAL_CERT_SHA256" "$REPO_SLUG" "$SITE_URL" <<'PY'
import re
import sys
from pathlib import Path

(
    version_name,
    apk_filename,
    apk_url,
    apk_sha256,
    apk_size_raw,
    notes_en_path,
    notes_es_path,
    out_path,
    cert_sha_raw,
    repo_slug,
    site_url,
) = sys.argv[1:]

apk_size = int(apk_size_raw)
size_mb = f"{apk_size / 1_000_000:.1f}"
cert_sha_colon = ":".join(cert_sha_raw[i:i + 2] for i in range(0, len(cert_sha_raw), 2))


def parse_bullets(path: str) -> list[str]:
    items: list[str] = []
    for raw in Path(path).read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line:
            continue
        if re.match(r"^Aura Music\b.*:$", line, flags=re.IGNORECASE):
            continue
        if line.startswith("- ") or line.startswith("• "):
            line = line[2:].lstrip()
        elif line in ("-", "•"):
            continue
        if line:
            items.append(line)
    return items


en_bullets = "\n".join(f"- {item}" for item in parse_bullets(notes_en_path))
es_bullets = "\n".join(f"- {item}" for item in parse_bullets(notes_es_path))

body = f"""<p align="center"><img src="https://raw.githubusercontent.com/{repo_slug}/main/fastlane/metadata/android/en-US/images/featureGraphic.png" width="640" alt="Aura Music"></p>

**Aura Music {version_name}** — Offline folder-based music player for Android.

## Download

👉 **[{apk_filename}]({apk_url})** ({size_mb} MB · Android 7.0+ · arm64)

Open the file on your phone and allow installation from your browser or file manager if Android asks.

## What's new

{en_bullets}

Full list: [CHANGELOG.md](https://github.com/{repo_slug}/blob/main/CHANGELOG.md) · Website: {site_url}

## Verify the APK

```text
Signing certificate: CN=Aura Music, OU=y0ner, C=CO
Certificate SHA-256: {cert_sha_colon}
APK file SHA-256:    {apk_sha256}
```

---

**Español:**

{es_bullets}
"""

Path(out_path).write_text(body, encoding="utf-8")
PY

if [ "$DRY_RUN" = true ]; then
  echo "   [dry-run] Ejecutaría:"
  echo "   gh release create \"$TAG_NAME\" \"$DIST_APK\" --target main --title \"Aura Music ${VERSION_NAME}\" --notes-file <notas> --latest"
  echo "   [dry-run] Notas generadas:"
  sed 's/^/     | /' "$TMP_NOTES"
else
  gh release create "$TAG_NAME" "$DIST_APK" \
    --target main \
    --title "Aura Music ${VERSION_NAME}" \
    --notes-file "$TMP_NOTES" \
    --latest
fi

echo "▶ [5/7] Verificando descarga pública en GitHub Releases..."
if [ "$DRY_RUN" = true ]; then
  echo "   [dry-run] Verificaría HTTP 200 con curl -sIL en: $APK_URL"
else
  HTTP_CODE="000"
  for intento in 1 2 3 4 5; do
    HTTP_CODE="$(curl -sIL -o /dev/null -w '%{http_code}' "$APK_URL" || true)"
    HTTP_CODE="${HTTP_CODE:-000}"
    if [ "$HTTP_CODE" = "200" ]; then
      break
    fi
    echo "   Intento $intento/5 devolvió HTTP $HTTP_CODE; reintentando en 2 s..."
    sleep 2
  done
  if [ "$HTTP_CODE" != "200" ]; then
    echo "Error: la URL de la release ($APK_URL) devolvió HTTP $HTTP_CODE (se esperaba 200)." >&2
    echo "No se actualizará website/version.json. Consulta docs/actualizaciones/PUBLICAR.md." >&2
    exit 1
  fi
  echo "   Descarga verificada (HTTP 200): $APK_URL"
fi

echo "▶ [6/7] Generando website/version.json y desplegando web..."
TMP_JSON="$(mktemp)"
dart run tool/version_json.dart \
  --name "$VERSION_NAME" \
  --code "$VERSION_CODE" \
  --min-sdk "$MIN_SDK" \
  --date "$PUBLISHED_AT" \
  --url "$APK_URL" \
  --sha256 "$APK_SHA256" \
  --size "$APK_SIZE" \
  --notes-es "$NOTES_ES" \
  --notes-en "$NOTES_EN" > "$TMP_JSON"

if [ "$DRY_RUN" = true ]; then
  echo "   [dry-run] JSON generado por dart run tool/version_json.dart:"
  sed 's/^/     | /' "$TMP_JSON"
  echo "   [dry-run] Escribiría website/version.json, haría commit 'chore(release): version.json ${VERSION_NAME}',"
  echo "   [dry-run] haría git push origin main y ejecutaría: (cd website && vercel deploy --prod --yes)"
else
  cp "$TMP_JSON" website/version.json
  git add website/version.json
  if ! git diff --cached --quiet; then
    git commit -m "chore(release): version.json ${VERSION_NAME}"
  fi
  git push origin main
  (cd website && vercel deploy --prod --yes)
fi

echo "▶ [7/7] Verificando ${SITE_URL}/version.json..."
if [ "$DRY_RUN" = true ]; then
  echo "   [dry-run] Verificaría que ${SITE_URL}/version.json devuelva versionCode=${VERSION_CODE}."
  echo "✔ Simulación completada sin errores."
else
  VERIFIED=false
  for intento in 1 2 3 4 5; do
    REMOTE_JSON="$(curl -fsSL "${SITE_URL}/version.json" 2>/dev/null || true)"
    if [ -n "$REMOTE_JSON" ] && python3 - "$REMOTE_JSON" "$VERSION_CODE" <<'PY'
import json
import sys
data = json.loads(sys.argv[1])
expected_code = int(sys.argv[2])
sys.exit(0 if data.get("versionCode") == expected_code else 1)
PY
    then
      VERIFIED=true
      break
    fi
    echo "   Intento $intento/5 pendiente de propagación; reintentando en 3 s..."
    sleep 3
  done

  if [ "$VERIFIED" != true ]; then
    echo "Error: ${SITE_URL}/version.json aún no devuelve versionCode=${VERSION_CODE}." >&2
    echo "Consulta docs/actualizaciones/PUBLICAR.md para verificar o reintentar el despliegue web." >&2
    exit 1
  fi
  echo "✔ Versión ${VERSION_NAME} (code ${VERSION_CODE}) publicada y verificada."
fi
