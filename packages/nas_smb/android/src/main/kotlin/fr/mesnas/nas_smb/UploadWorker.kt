package fr.mesnas.nas_smb

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import java.io.File
import java.io.RandomAccessFile
import java.util.concurrent.TimeUnit

/**
 * Envoi d'un fichier vers le NAS, exécuté par WorkManager (survit à la
 * fermeture de l'appli, attend le réseau, réessaie après une coupure).
 *
 * 1. Écrit dans ".<id>.mesnas-part" (reprend à la taille déjà envoyée).
 * 2. Vérifie que la taille distante == taille locale.
 * 3. Renomme vers le nom final (remplace uniquement si l'utilisateur l'a confirmé).
 */
class UploadWorker(ctx: Context, params: WorkerParameters) : Worker(ctx, params) {

    private class Stopped : Exception()

    private val store = UploadStore(applicationContext)

    override fun doWork(): Result {
        val id = inputData.getString("id") ?: return Result.failure()
        val rec = store.get(id) ?: return Result.failure()
        if (rec.optString("state") == "cancelled") return Result.failure()
        if (!SmbManager.isInitialized()) SmbManager.credentials = CredentialStore(applicationContext)

        val name = rec.getString("name")
        val nasId = rec.getString("nasId")
        val shareName = rec.getString("share")
        val dir = rec.getString("dir")
        val local = File(rec.getString("localPath"))
        val replace = rec.optBoolean("replace", false)

        store.update(id) { it.put("state", "running"); it.remove("error") }
        notify(id, name, rec.optLong("done"), rec.optLong("total"))

        return try {
            if (!local.exists()) throw SmbError("NOT_FOUND", "Fichier local introuvable")
            val total = local.length()
            val finalPath = SmbManager.join(dir, name)
            val tempPath = SmbManager.join(dir, UploadStore.tempName(id))

            SmbManager.withShare(nasId, shareName) { s ->
                val p = SmbManager::p
                if (!replace && s.fileExists(p(finalPath))) throw SmbError("EXISTS")

                var offset = if (s.fileExists(p(tempPath)))
                    s.getFileInformation(p(tempPath)).standardInformation.endOfFile else 0L
                val restart = offset > total
                if (restart) offset = 0L

                val free = try { s.shareInformation.freeSpace } catch (_: Exception) { -1L }
                if (free in 0 until (total - offset)) throw SmbError("NO_SPACE")

                SmbManager.openForWrite(s, tempPath, truncate = restart).use { f ->
                    RandomAccessFile(local, "r").use { raf ->
                        raf.seek(offset)
                        val buf = ByteArray(CHUNK)
                        var pos = offset
                        var lastReport = 0L
                        while (true) {
                            if (isStopped) throw Stopped()
                            val n = raf.read(buf)
                            if (n <= 0) break
                            f.write(buf, pos, 0, n)
                            pos += n
                            val now = System.currentTimeMillis()
                            if (now - lastReport > 500 || pos == total) {
                                lastReport = now
                                store.update(id) { it.put("done", pos) }
                                setProgressAsync(workDataOf("done" to pos, "total" to total))
                                notify(id, name, pos, total)
                            }
                        }
                    }
                    f.flush()
                }

                val remoteSize = s.getFileInformation(p(tempPath)).standardInformation.endOfFile
                if (remoteSize != total) {
                    throw SmbError("SIZE_MISMATCH", "Taille distante $remoteSize ≠ $total")
                }
                SmbManager.renameIn(s, tempPath, finalPath, replace)
            }

            store.update(id) { it.put("state", "succeeded"); it.put("done", local.length()) }
            if (local.absolutePath.contains("/staging/")) {
                local.delete()
                local.parentFile?.takeIf { it.name != "staging" && it.list()?.isEmpty() == true }?.delete()
            }
            finalNotification(id, "Envoyé : $name", true)
            Result.success()
        } catch (e: Stopped) {
            // Arrêt par le système (limite d'environ 10 min par exécution, perte de
            // réseau…) ou annulation. Le fichier temporaire distant est conservé :
            // on replanifie un envoi neuf qui reprendra exactement à cet endroit.
            // (L'annulation, elle, supprime le temporaire dans cancelUpload.)
            cancelNotification(id)
            if (store.get(id)?.optString("state") != "cancelled") {
                store.update(id) { it.put("state", "queued") }
                enqueue(applicationContext, id)
            }
            Result.failure()
        } catch (e: Exception) {
            cancelNotification(id)
            if (store.get(id)?.optString("state") == "cancelled") return Result.failure()
            if (isStopped) {
                // Arrêté par le système pendant une opération SMB : même reprise.
                store.update(id) { it.put("state", "queued") }
                enqueue(applicationContext, id)
                return Result.failure()
            }
            val code = SmbManager.errorCode(e)
            if (code == "UNREACHABLE" && runAttemptCount < MAX_RETRIES) {
                store.update(id) { it.put("state", "queued"); it.put("error", code) }
                Result.retry()
            } else {
                store.update(id) { it.put("state", "failed"); it.put("error", code) }
                finalNotification(id, "Échec de l'envoi : $name", false)
                Result.failure()
            }
        }
    }

    private fun buildNotification(name: String, done: Long, total: Long) =
        NotificationCompat.Builder(applicationContext, CHANNEL)
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("Envoi vers le NAS")
            .setContentText(name)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setProgress(100, if (total > 0) ((done * 100) / total).toInt() else 0, total == 0L)
            .build()

    /**
     * Notification de progression ordinaire (pas de service de premier plan :
     * cela évite la déclaration "foreground service" exigée par Google Play).
     */
    private fun notify(id: String, name: String, done: Long, total: Long) {
        ensureChannel(applicationContext)
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        try { nm.notify(id.hashCode(), buildNotification(name, done, total)) } catch (_: SecurityException) {}
    }

    private fun cancelNotification(id: String) {
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(id.hashCode())
    }

    private fun finalNotification(id: String, text: String, ok: Boolean) {
        val nm = applicationContext.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(id.hashCode())
        ensureChannel(applicationContext)
        val n = NotificationCompat.Builder(applicationContext, CHANNEL)
            .setSmallIcon(if (ok) android.R.drawable.stat_sys_upload_done else android.R.drawable.stat_notify_error)
            .setContentTitle("Mes NAS")
            .setContentText(text)
            .setAutoCancel(true)
            .build()
        try { nm.notify(id.hashCode() + 1, n) } catch (_: SecurityException) {}
    }

    companion object {
        const val CHANNEL = "transfers"
        private const val CHUNK = 1024 * 1024
        private const val MAX_RETRIES = 20

        fun ensureChannel(ctx: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (nm.getNotificationChannel(CHANNEL) == null) {
                    nm.createNotificationChannel(
                        NotificationChannel(CHANNEL, "Transferts", NotificationManager.IMPORTANCE_LOW)
                    )
                }
            }
        }

        fun enqueue(ctx: Context, id: String) {
            val req = OneTimeWorkRequestBuilder<UploadWorker>()
                .setInputData(workDataOf("id" to id))
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.SECONDS)
                .addTag("upload")
                .build()
            WorkManager.getInstance(ctx).enqueueUniqueWork("upload-$id", ExistingWorkPolicy.REPLACE, req)
        }
    }
}
