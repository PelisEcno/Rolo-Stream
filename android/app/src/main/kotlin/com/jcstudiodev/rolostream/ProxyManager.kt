package com.jcstudiodev.rolostream

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.widget.Toast
import java.io.File

class ProxyManager(private val context: Context) {

    companion object {
        private const val TAG = "MediaFlowProxy"
        private const val PORT = 8888
        private const val API_PASSWORD = "changeme"
    }

    private var process: Process? = null

    /// MainActivity y el canal `startProxy` lo llaman casi a la vez: sin el lock, el segundo
    /// arranca otro proceso que falla con AddrInUse y pisa `process`.
    @Synchronized
    fun start() {
        if (process?.isAlive == true) {
            Log.d(TAG, "Proxy ya estaba corriendo")
            return
        }

        try {
            val nativeLibDir = context.applicationInfo.nativeLibraryDir
            val binaryPath = File(nativeLibDir, "libmediaflow-proxy.so").absolutePath
            
            Log.d(TAG, "Buscando binario en: $binaryPath")

            val outputFile = File(binaryPath)
            if (!outputFile.exists()) {
                Log.e(TAG, "❌ El binario no existe en $binaryPath")
                showToast("Motor de video no encontrado")
                return
            }

            killStaleProxies()

            val pb = ProcessBuilder(binaryPath)
            pb.environment().apply {
                put("APP__SERVER__HOST", "127.0.0.1")
                put("APP__SERVER__PORT", PORT.toString())
                put("APP__AUTH__API_PASSWORD", API_PASSWORD)
                put("APP__SERVER__WORKERS", "1")
            }
            pb.redirectErrorStream(true)

            process = pb.start()

            Thread {
                try {
                    process?.inputStream?.bufferedReader()?.forEachLine { line ->
                        Log.d(TAG, "[proxy] $line")
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "Error leyendo logs: ${e.message}")
                }
            }.start()

        } catch (e: Exception) {
            Log.e(TAG, "❌ Error arrancando proxy: ${e.message}", e)
            showToast("Error al iniciar el reproductor")
        }
    }

    /// Un proxy lanzado por una instancia anterior de la app (o por la versión antes de
    /// actualizar) queda huérfano y sigue ocupando el puerto: el nuevo falla con AddrInUse y la
    /// app acaba hablando con el binario viejo hasta reiniciar el teléfono. Son de nuestro UID,
    /// así que se pueden matar.
    private fun killStaleProxies() {
        val myUid = android.os.Process.myUid()
        var killed = 0
        File("/proc").listFiles()?.forEach { dir ->
            val pid = dir.name.toIntOrNull() ?: return@forEach
            try {
                if (android.system.Os.stat(dir.path).st_uid != myUid) return@forEach
                val cmd = File(dir, "cmdline").readText()
                if (cmd.contains("libmediaflow-proxy.so")) {
                    android.os.Process.killProcess(pid)
                    killed++
                    Log.d(TAG, "Proxy huérfano detenido (pid $pid)")
                }
            } catch (_: Exception) {
                // El proceso terminó o no es legible: no es nuestro.
            }
        }
        if (killed > 0) Thread.sleep(400) // que el sistema libere el puerto
    }

    /// start() corre en un hilo de fondo: un Toast desde ahí lanza una excepción que cierra la app.
    private fun showToast(message: String) {
        Handler(Looper.getMainLooper()).post {
            Toast.makeText(context, message, Toast.LENGTH_LONG).show()
        }
    }

    /// El proceso puede seguir vivo pero sin responder en el puerto: se mata y se lanza otro.
    fun restart() {
        stop()
        Thread.sleep(400) // que el sistema libere el puerto
        start()
    }

    @Synchronized
    fun stop() {
        try {
            process?.destroy()
            process = null
            Log.d(TAG, "🛑 Proxy detenido")
        } catch (e: Exception) {
            Log.e(TAG, "Error deteniendo proxy: ${e.message}")
        }
    }

    fun isRunning(): Boolean = process?.isAlive == true
}