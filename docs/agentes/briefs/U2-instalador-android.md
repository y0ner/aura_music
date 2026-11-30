# Brief U2 · Canal `aura/update` e instalador de Android (Kotlin)

- **Rama:** `feat/actualizaciones-android` · **Worktree:** `~/Desktop/Projects/worktrees/aura-act-android` · **Base:** `integracion/actualizaciones`
- **Lee primero:** `AGENTS.md` y **completo** `docs/actualizaciones/README.md`, en especial la tabla del canal `aura/update`.
- **Objetivo:** que Dart pueda saber la versión instalada y si la APK es la oficial, y pedir a Android que instale una APK descargada con `PackageInstaller`, conservando los datos de la app.

## Contexto

- `android/app/src/main/kotlin/com/yoner/auramusic/aura_music/MainActivity.kt` hoy es `class MainActivity : AudioServiceActivity()` (de `audio_service`, que extiende `FlutterActivity`). Hay que conservar esa herencia.
- Otro agente escribe el lado Dart a la vez y depende de **los nombres exactos** de métodos, argumentos y valores de la especificación. No los cambies.
- Certificado oficial (SHA-256 del certificado firmante, en hexadecimal y mayúsculas, sin `:`): `A779B55E1E053BA613A0A224A618EF619DBDA06276265B3ACB8878540EF439D8`.
- `minSdk` 24 y `compileSdk` 37. Usa `Build.VERSION.SDK_INT` para las ramas por API:
  - firmas: `GET_SIGNING_CERTIFICATES` + `signingInfo` en API 28+, `GET_SIGNATURES` antes;
  - `longVersionCode` en API 28+;
  - `canRequestPackageInstalls()` en API 26+.
- No hay pruebas automáticas de Kotlin en el repo. El jefe compila la APK y la prueba en el Xiaomi.

## Archivos permitidos

- `android/app/src/main/kotlin/com/yoner/auramusic/aura_music/MainActivity.kt`
- `android/app/src/main/kotlin/com/yoner/auramusic/aura_music/UpdateInstaller.kt` (**nuevo**)
- `android/app/src/main/AndroidManifest.xml` (solo el permiso y el receptor)

## Qué hacer

1. **`AndroidManifest.xml`:**
   - `<uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>`, con un comentario en español: solo se usa para las actualizaciones propias de Aura;
   - el `<receiver>` de estado de la instalación (`exported="false"`).
2. **`UpdateInstaller.kt`:**
   - **Información de la app:**
     - `versionCode(context)`, `versionName(context)`, `sdkInt()`;
     - `isOfficialBuild(context)`: calcula el SHA-256 de cada certificado firmante con `MessageDigest` y lo compara con la constante.
   - **Permiso de instalación:**
     - `canInstallPackages(context)`;
     - `openInstallPermissionSettings(activity)`: `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` con `Uri.parse("package:" + packageName)`.
   - **`install(context, path): String`:**
     - valida que el archivo exista y que esté dentro de `context.cacheDir` (si no, `"error:ruta no permitida"`);
     - si no hay permiso → `"needs_permission"`;
     - si hay: `PackageInstaller.SessionParams(MODE_FULL_INSTALL)` con `setAppPackageName(packageName)`, y `setRequireUserAction(USER_ACTION_NOT_REQUIRED)` en API 31+ (Android igual pide confirmación si hace falta);
     - copia el archivo en la sesión con `openWrite`/`fsync` y `commit` con un `PendingIntent` (`FLAG_MUTABLE` en API 31+, por el extra de estado) hacia el receptor;
     - devuelve `"committed"`; cualquier excepción → `"error:<mensaje>"`.
   - **Receptor de estado:**
     - `STATUS_PENDING_USER_ACTION` → inicia el `Intent.EXTRA_INTENT` con `FLAG_ACTIVITY_NEW_TASK`;
     - `STATUS_SUCCESS` → `success`;
     - `STATUS_FAILURE_ABORTED` → `cancelled`;
     - otros → `failure`, con `PackageInstaller.EXTRA_STATUS_MESSAGE`.
     
     Informa a Dart con `invokeMethod("onInstallStatus", mapOf("status" to …, "message" to …))` en el hilo principal. Hazlo mediante una referencia al canal que guarda `MainActivity` (puede ser nula si la actividad ya no existe: en ese caso, `Log.w`).
3. **`MainActivity.kt`:**
   - `override fun configureFlutterEngine(flutterEngine: FlutterEngine)`, llamando primero a `super`;
   - crea `MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "aura/update")` y atiende los 7 métodos de la tabla;
   - método desconocido → `result.notImplemented()`; excepción → `result.error("update", mensaje, null)`;
   - libera la referencia en `cleanUpFlutterEngine`.
4. Comentarios en español explicando el porqué (firma oficial, `FLAG_MUTABLE`, usuario que confirma).

## Criterios de aceptación

- [ ] `grep -n "REQUEST_INSTALL_PACKAGES" android/app/src/main/AndroidManifest.xml` aparece una vez.
- [ ] `grep -c "\"getVersionCode\"\|\"getVersionName\"\|\"getSdkInt\"\|\"isOfficialBuild\"\|\"canInstallPackages\"\|\"openInstallPermissionSettings\"\|\"installApk\"" android/app/src/main/kotlin/com/yoner/auramusic/aura_music/MainActivity.kt` da 7.
- [ ] `grep -n "AudioServiceActivity" MainActivity.kt` sigue presente.
- [ ] Sin `TODO` ni excepciones tragadas (como mínimo `Log.w`).
- [ ] `flutter analyze --no-pub` sin problemas (no analiza Kotlin, pero no debe empeorar). El jefe compila con Gradle.

## Qué probará el humano

Con una versión nueva publicada:
- al tocar «Actualizar», Android pide permiso la primera vez y luego confirma la instalación;
- la app se reabre en la versión nueva con sus Me gusta intactos.
