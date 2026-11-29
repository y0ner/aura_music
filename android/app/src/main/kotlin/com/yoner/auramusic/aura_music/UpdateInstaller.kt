package com.yoner.auramusic.aura_music

import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.util.Log
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.Executors

/**
 * Utilidad nativa para consultar la versión instalada, validar la firma oficial
 * e instalar APKs de actualización mediante [PackageInstaller].
 */
object UpdateInstaller {
    private const val TAG = "AuraUpdate"

    // SHA-256 del certificado de lanzamiento oficial de Aura Music (hex en mayúsculas sin ':').
    // Solo las copias firmadas con esta clave participan en las actualizaciones dentro de la app,
    // evitando que compilaciones debug o modificadas fallen por firma incompatible al actualizar.
    private const val OFFICIAL_CERT_SHA256 =
        "A779B55E1E053BA613A0A224A618EF619DBDA06276265B3ACB8878540EF439D8"

    private const val ACTION_INSTALL_STATUS =
        "com.yoner.auramusic.aura_music.ACTION_INSTALL_STATUS"

    private val HEX_DIGITS = "0123456789ABCDEF".toCharArray()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val installExecutor = Executors.newSingleThreadExecutor()

    fun versionCode(context: Context): Long {
        val info = getPackageInfo(context, 0)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }
    }

    fun versionName(context: Context): String {
        val info = getPackageInfo(context, 0)
        return info.versionName ?: ""
    }

    fun sdkInt(): Int = Build.VERSION.SDK_INT

    fun isOfficialBuild(context: Context): Boolean {
        return try {
            val signatures = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val info = getPackageInfo(context, PackageManager.GET_SIGNING_CERTIFICATES)
                val signingInfo = info.signingInfo ?: return false
                if (signingInfo.hasMultipleSigners()) {
                    signingInfo.apkContentsSigners ?: emptyArray()
                } else {
                    signingInfo.signingCertificateHistory
                        ?: signingInfo.apkContentsSigners
                        ?: emptyArray()
                }
            } else {
                @Suppress("DEPRECATION")
                val info = getPackageInfo(context, PackageManager.GET_SIGNATURES)
                @Suppress("DEPRECATION")
                info.signatures ?: emptyArray()
            }
            signatures.any { signature ->
                sha256Hex(signature.toByteArray()) == OFFICIAL_CERT_SHA256
            }
        } catch (e: Exception) {
            Log.w(TAG, "No se pudo verificar el certificado firmante", e)
            false
        }
    }

    fun canInstallPackages(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    fun openInstallPermissionSettings(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val intent = Intent(
            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
            Uri.parse("package:${activity.packageName}"),
        )
        activity.startActivity(intent)
    }

    fun installInBackground(
        context: Context,
        path: String,
        onFinished: (String) -> Unit,
    ) {
        val appContext = context.applicationContext
        installExecutor.execute {
            val outcome = install(appContext, path)
            mainHandler.post { onFinished(outcome) }
        }
    }

    fun install(context: Context, path: String): String {
        var session: PackageInstaller.Session? = null
        var sessionId: Int? = null
        var committed = false
        val packageInstaller = context.packageManager.packageInstaller

        try {
            if (path.isBlank()) {
                return "error:ruta no permitida"
            }
            val cacheRoot = context.cacheDir.canonicalFile
            val apkFile = File(path).canonicalFile
            val cachePrefix = cacheRoot.path.let {
                if (it.endsWith(File.separator)) it else it + File.separator
            }
            // Solo se permite instalar APKs descargadas dentro del caché privado de la app.
            if (!apkFile.path.startsWith(cachePrefix) || !apkFile.isFile) {
                return "error:ruta no permitida"
            }

            if (!canInstallPackages(context)) {
                return "needs_permission"
            }

            val apkSize = apkFile.length()
            val params = PackageInstaller.SessionParams(
                PackageInstaller.SessionParams.MODE_FULL_INSTALL,
            ).apply {
                setAppPackageName(context.packageName)
                setSize(apkSize)
                // En Android 12+ indica que no se fuerce interacción adicional si el sistema
                // no la exige; para autoactualizaciones por REQUEST_INSTALL_PACKAGES Android
                // igual solicita confirmación al usuario mediante STATUS_PENDING_USER_ACTION.
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
                }
            }

            val createdId = packageInstaller.createSession(params)
            sessionId = createdId
            val openedSession = packageInstaller.openSession(createdId)
            session = openedSession

            openedSession.openWrite("base.apk", 0, apkSize).use { out ->
                apkFile.inputStream().use { input ->
                    input.copyTo(out)
                }
                openedSession.fsync(out)
            }

            val statusIntent = Intent(context, UpdateStatusReceiver::class.java).apply {
                action = ACTION_INSTALL_STATUS
            }
            // FLAG_MUTABLE es obligatorio en Android 12+ porque PackageInstaller añade a este
            // PendingIntent los extras con el resultado (EXTRA_STATUS, EXTRA_INTENT, etc.).
            // El Intent es explícito para cumplir también con las restricciones de Android 14+.
            val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }
            val callbackIntent = PendingIntent.getBroadcast(
                context,
                createdId,
                statusIntent,
                pendingFlags,
            )

            openedSession.commit(callbackIntent.intentSender)
            committed = true
            return "committed"
        } catch (e: Exception) {
            Log.w(TAG, "Error al iniciar la instalación de la APK", e)
            if (!committed) {
                abandonQuietly(packageInstaller, session, sessionId)
            }
            return "error:${e.message ?: e::class.java.simpleName}"
        } finally {
            try {
                session?.close()
            } catch (e: Exception) {
                Log.w(TAG, "No se pudo cerrar la sesión de PackageInstaller", e)
            }
        }
    }

    internal fun notifyInstallStatus(status: String, message: String?) {
        val dispatch = Runnable {
            val channel = MainActivity.updateChannel
            if (channel == null) {
                Log.w(TAG, "Canal aura/update no disponible; estado=$status mensaje=$message")
                return@Runnable
            }
            try {
                channel.invokeMethod(
                    "onInstallStatus",
                    mapOf(
                        "status" to status,
                        "message" to message,
                    ),
                )
            } catch (e: Exception) {
                Log.w(TAG, "No se pudo enviar onInstallStatus a Dart", e)
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            dispatch.run()
        } else {
            mainHandler.post(dispatch)
        }
    }

    private fun abandonQuietly(
        packageInstaller: PackageInstaller,
        session: PackageInstaller.Session?,
        sessionId: Int?,
    ) {
        try {
            if (session != null) {
                session.abandon()
            } else if (sessionId != null) {
                packageInstaller.abandonSession(sessionId)
            }
        } catch (e: Exception) {
            Log.w(TAG, "No se pudo abandonar la sesión de instalación", e)
        }
    }

    private fun getPackageInfo(context: Context, flags: Int): PackageInfo {
        val pm = context.packageManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.getPackageInfo(
                context.packageName,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            pm.getPackageInfo(context.packageName, flags)
        }
    }

    private fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        val chars = CharArray(digest.size * 2)
        for (i in digest.indices) {
            val value = digest[i].toInt() and 0xFF
            chars[i * 2] = HEX_DIGITS[value ushr 4]
            chars[i * 2 + 1] = HEX_DIGITS[value and 0x0F]
        }
        return String(chars)
    }
}

/**
 * Receptor del resultado emitido por [PackageInstaller] tras confirmar o fallar la sesión.
 */
class UpdateStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!intent.hasExtra(PackageInstaller.EXTRA_STATUS)) {
            Log.w(TAG, "Broadcast recibido sin EXTRA_STATUS")
            return
        }

        val status = intent.getIntExtra(
            PackageInstaller.EXTRA_STATUS,
            PackageInstaller.STATUS_FAILURE,
        )
        val rawMessage = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)

        when (status) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                val confirmIntent: Intent? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                }
                if (confirmIntent == null) {
                    Log.w(TAG, "STATUS_PENDING_USER_ACTION recibido sin Intent.EXTRA_INTENT")
                    UpdateInstaller.notifyInstallStatus(
                        "failure",
                        rawMessage ?: "No se pudo abrir la confirmación de instalación",
                    )
                    return
                }
                // El usuario debe confirmar la actualización; desde un BroadcastReceiver
                // es obligatorio iniciar la actividad de confirmación con FLAG_ACTIVITY_NEW_TASK.
                confirmIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                try {
                    context.startActivity(confirmIntent)
                } catch (e: Exception) {
                    Log.w(TAG, "No se pudo abrir la pantalla de confirmación del instalador", e)
                    UpdateInstaller.notifyInstallStatus(
                        "failure",
                        e.message ?: "No se pudo abrir la pantalla de confirmación",
                    )
                }
            }

            PackageInstaller.STATUS_SUCCESS -> {
                UpdateInstaller.notifyInstallStatus("success", null)
            }

            PackageInstaller.STATUS_FAILURE_ABORTED -> {
                UpdateInstaller.notifyInstallStatus("cancelled", rawMessage)
            }

            else -> {
                val message = rawMessage?.takeIf { it.isNotBlank() }
                    ?: "Error al instalar la actualización (código $status)"
                UpdateInstaller.notifyInstallStatus("failure", message)
            }
        }
    }

    private companion object {
        const val TAG = "AuraUpdateReceiver"
    }
}
