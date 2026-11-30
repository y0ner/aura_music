package com.yoner.auramusic.aura_music

// AudioServiceActivity habilita el servicio de media en primer plano, que
// dibuja la notificación estilo YouTube Music y responde a los botones del
// auricular y de la sombra de notificaciones incluso con la app de fondo.
import android.util.Log
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var activeChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getVersionCode" -> result.success(UpdateInstaller.versionCode(this))
                    "getVersionName" -> result.success(UpdateInstaller.versionName(this))
                    "getSdkInt" -> result.success(UpdateInstaller.sdkInt())
                    "isOfficialBuild" -> result.success(UpdateInstaller.isOfficialBuild(this))
                    "canInstallPackages" -> result.success(UpdateInstaller.canInstallPackages(this))
                    "openInstallPermissionSettings" -> {
                        UpdateInstaller.openInstallPermissionSettings(this)
                        result.success(null)
                    }
                    "installApk" -> {
                        val path = call.argument<Any?>("path") as? String
                        if (path == null) {
                            result.error("update", "Falta la ruta de la APK", null)
                            return@setMethodCallHandler
                        }
                        // La copia de la APK a la sesión de PackageInstaller se ejecuta fuera del
                        // hilo principal para evitar bloqueos de interfaz durante el copiado.
                        UpdateInstaller.installInBackground(this, path) { outcome ->
                            result.success(outcome)
                        }
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                Log.w(TAG, "Error atendiendo el método ${call.method}", e)
                result.error("update", e.message ?: "Error inesperado", null)
            }
        }
        activeChannel = channel
        updateChannel = channel
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // Solo limpiamos si sigue activa nuestra instancia, evitando borrar el canal
        // de una actividad recién recreada cuando audio_service comparte el motor.
        if (updateChannel === activeChannel) {
            activeChannel?.setMethodCallHandler(null)
            updateChannel = null
        }
        activeChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    companion object {
        private const val TAG = "AuraUpdate"
        private const val CHANNEL_NAME = "aura/update"

        // Referencia compartida con el BroadcastReceiver de instalación para reportar
        // onInstallStatus a Dart; puede ser null si la actividad ya fue destruida.
        @Volatile
        internal var updateChannel: MethodChannel? = null
            private set
    }
}
