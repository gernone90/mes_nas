package fr.mesnas.nas_smb

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.pdf.PdfRenderer
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.work.WorkInfo
import androidx.work.WorkManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.Executors

class NasSmbPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {

    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private lateinit var uploads: UploadStore
    private var activity: Activity? = null
    private var binding: ActivityPluginBinding? = null

    /** Toutes les opérations réseau / disque tournent hors du thread UI. */
    private val io = Executors.newFixedThreadPool(6)
    private val copyExecutor = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val sharedFiles = mutableListOf<Map<String, Any?>>()

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        context = b.applicationContext
        SmbManager.credentials = CredentialStore(context)
        uploads = UploadStore(context)
        UploadWorker.ensureChannel(context)
        channel = MethodChannel(b.binaryMessenger, "fr.mesnas/smb")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    // ---------- Activité : réception du menu « Partager » ----------

    private val newIntentListener = { intent: Intent -> handleShareIntent(intent); false }

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        activity = b.activity
        binding = b
        b.addOnNewIntentListener(newIntentListener)
        handleShareIntent(b.activity.intent)
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)
    override fun onDetachedFromActivity() {
        binding?.removeOnNewIntentListener(newIntentListener)
        binding = null
        activity = null
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null || intent.getBooleanExtra(HANDLED, false)) return
        val uris: List<Uri> = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(streamExtra(intent))
            Intent.ACTION_SEND_MULTIPLE -> streamListExtra(intent)
            else -> emptyList()
        }
        if (uris.isEmpty()) return
        intent.putExtra(HANDLED, true)
        // Copie immédiate : la permission de lecture sur ces URI est temporaire.
        copyExecutor.execute {
            val copied = uris.mapNotNull { copyToStaging(it) }
            synchronized(sharedFiles) { sharedFiles.addAll(copied) }
            main.post { channel.invokeMethod("onSharedFiles", null) }
        }
    }

    @Suppress("DEPRECATION")
    private fun streamExtra(i: Intent): Uri? =
        if (Build.VERSION.SDK_INT >= 33) i.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else i.getParcelableExtra(Intent.EXTRA_STREAM)

    @Suppress("DEPRECATION")
    private fun streamListExtra(i: Intent): List<Uri> =
        (if (Build.VERSION.SDK_INT >= 33) i.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        else i.getParcelableArrayListExtra(Intent.EXTRA_STREAM)) ?: emptyList()

    private fun copyToStaging(uri: Uri): Map<String, Any?>? = try {
        var name = "fichier"
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0)?.let { name = it }
        }
        name = name.replace('/', '_').replace('\\', '_')
        val dir = File(context.filesDir, "staging/${UUID.randomUUID()}").apply { mkdirs() }
        val out = File(dir, name)
        context.contentResolver.openInputStream(uri)!!.use { input ->
            FileOutputStream(out).use { input.copyTo(it, 1024 * 1024) }
        }
        mapOf("path" to out.absolutePath, "name" to name, "size" to out.length())
    } catch (_: Exception) { null }

    // ---------- Appels Dart ----------

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestNotificationPermission" -> {
                val a = activity
                if (a != null && Build.VERSION.SDK_INT >= 33 &&
                    ContextCompat.checkSelfPermission(a, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                ) {
                    ActivityCompat.requestPermissions(a, arrayOf(Manifest.permission.POST_NOTIFICATIONS), 4711)
                }
                result.success(null)
            }
            "openUrl" -> {
                val url = call.argument<String>("url") ?: ""
                if (!url.startsWith("https://")) { result.success(false); return }
                try {
                    context.startActivity(
                        Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    )
                    result.success(true)
                } catch (_: Exception) { result.success(false) }
            }
            "openTailscale" -> {
                val launch = context.packageManager.getLaunchIntentForPackage("com.tailscale.ipn")
                if (launch != null) {
                    launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    context.startActivity(launch)
                    result.success(true)
                } else {
                    try {
                        context.startActivity(
                            Intent(Intent.ACTION_VIEW, Uri.parse("market://details?id=com.tailscale.ipn"))
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                    } catch (_: Exception) {}
                    result.success(false)
                }
            }
            "openAdmin" -> {
                val i = Intent(activity ?: context, AdminWebActivity::class.java)
                    .putExtra(AdminWebActivity.EXTRA_URL, call.argument<String>("url"))
                    .putExtra(AdminWebActivity.EXTRA_HOST, call.argument<String>("allowedHost"))
                    .putExtra(AdminWebActivity.EXTRA_TITLE, call.argument<String>("title"))
                if (activity == null) i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                (activity ?: context).startActivity(i)
                result.success(null)
            }
            "beginBackgroundTask", "endBackgroundTask" -> result.success(null)
            else -> io.execute { runBackground(call, result) }
        }
    }

    private fun ok(r: MethodChannel.Result, v: Any?) = main.post { r.success(v) }

    private fun fail(r: MethodChannel.Result, e: Throwable) {
        val code = SmbManager.errorCode(e)
        // Message volontairement générique : ne contient jamais d'identifiant.
        val msg = if (e is SmbError) e.message else e.javaClass.simpleName
        main.post { r.error(code, msg, null) }
    }

    private fun runBackground(call: MethodCall, r: MethodChannel.Result) {
        try {
            val nasId: String? = call.argument("nasId")
            val share: String? = call.argument("share")
            val path: String? = call.argument("path")
            when (call.method) {
                "saveCredentials" -> {
                    SmbManager.credentials.save(
                        nasId!!,
                        CredentialStore.Creds(
                            call.argument<String>("host")!!.trim(),
                            call.argument<String>("username")!!,
                            call.argument<String>("password")!!,
                            call.argument<String>("domain") ?: ""
                        )
                    )
                    SmbManager.drop(nasId)
                    ok(r, null)
                }
                "loadCredentials" -> {
                    val c = SmbManager.credentials.load(nasId!!)
                    ok(r, c?.let {
                        mapOf("host" to it.host, "username" to it.username, "password" to it.password, "domain" to it.domain)
                    })
                }
                "deleteCredentials" -> {
                    SmbManager.credentials.delete(nasId!!); SmbManager.drop(nasId); ok(r, null)
                }
                "connect" -> { SmbManager.connect(nasId!!); ok(r, null) }
                "resetConnections" -> { SmbManager.resetAll(); ok(r, null) }
                "listShares" -> ok(r, SmbManager.listShares(nasId!!))
                "list" -> ok(r, SmbManager.list(nasId!!, share!!, path!!))
                "stat" -> ok(r, SmbManager.stat(nasId!!, share!!, path!!))
                "mkdir" -> { SmbManager.mkdir(nasId!!, share!!, path!!); ok(r, null) }
                "freeSpace" -> ok(r, SmbManager.freeSpace(nasId!!, share!!))
                "openRead" -> ok(r, SmbManager.openRead(nasId!!, share!!, path!!))
                "read" -> ok(
                    r, SmbManager.read(
                        call.argument<Int>("handle")!!,
                        call.argument<Number>("offset")!!.toLong(),
                        call.argument<Int>("length")!!
                    )
                )
                "closeRead" -> { SmbManager.closeRead(call.argument<Int>("handle")!!); ok(r, null) }
                "writeAt" -> {
                    SmbManager.writeAt(
                        nasId!!, share!!, path!!,
                        call.argument<Number>("offset")!!.toLong(),
                        call.argument<ByteArray>("data")!!
                    ); ok(r, null)
                }
                "rename" -> {
                    SmbManager.rename(
                        nasId!!, share!!, call.argument("from")!!, call.argument("to")!!,
                        call.argument<Boolean>("replace") ?: false
                    ); ok(r, null)
                }
                "removeTempFile" -> { SmbManager.removeTempFile(nasId!!, share!!, path!!); ok(r, null) }
                "delete" -> {
                    SmbManager.delete(nasId!!, share!!, path!!, call.argument<Boolean>("isDir") ?: false)
                    ok(r, null)
                }

                "enqueueUpload" -> {
                    val id = call.argument<String>("id")!!
                    uploads.put(
                        JSONObject()
                            .put("id", id)
                            .put("nasId", nasId)
                            .put("share", share)
                            .put("dir", call.argument<String>("dir"))
                            .put("name", call.argument<String>("name"))
                            .put("localPath", call.argument<String>("localPath"))
                            .put("total", call.argument<Number>("total")!!.toLong())
                            .put("replace", call.argument<Boolean>("replace") ?: false)
                            .put("state", "queued")
                            .put("done", 0L)
                            .put("created", System.currentTimeMillis())
                    )
                    UploadWorker.enqueue(context, id)
                    ok(r, null)
                }
                "listUploads" -> ok(r, listUploads())
                "cancelUpload" -> {
                    val id = call.argument<String>("id")!!
                    val rec = uploads.update(id) { it.put("state", "cancelled") }
                    WorkManager.getInstance(context).cancelUniqueWork("upload-$id")
                    ok(r, null)
                    if (rec != null) {
                        // Nettoyage du fichier temporaire distant (le nôtre uniquement).
                        Thread.sleep(1500)
                        try {
                            SmbManager.removeTempFile(
                                rec.getString("nasId"), rec.getString("share"),
                                SmbManager.join(rec.getString("dir"), UploadStore.tempName(id))
                            )
                        } catch (_: Exception) {}
                        val local = File(rec.getString("localPath"))
                        if (local.absolutePath.contains("/staging/")) local.delete()
                    }
                }
                "retryUpload" -> {
                    val id = call.argument<String>("id")!!
                    uploads.update(id) { o ->
                        o.put("state", "queued")
                        o.remove("error")
                        call.argument<Boolean>("replace")?.let { o.put("replace", it) }
                        call.argument<String>("newName")?.let { o.put("name", it) }
                    }
                    UploadWorker.enqueue(context, id)
                    ok(r, null)
                }
                "clearFinishedUploads" -> {
                    uploads.all().filter { it.optString("state") in setOf("succeeded", "cancelled") }
                        .forEach { uploads.remove(it.getString("id")) }
                    WorkManager.getInstance(context).pruneWork()
                    ok(r, null)
                }

                "takeSharedFiles" -> {
                    // Attend la fin des copies en cours.
                    copyExecutor.submit {}.get()
                    val l = synchronized(sharedFiles) { sharedFiles.toList().also { sharedFiles.clear() } }
                    ok(r, l)
                }
                "saveToDownloads" -> ok(r, saveToDownloads(call.argument("localPath")!!, call.argument("name")!!))
                "convertToJpeg" -> ok(r, convertToJpeg(call.argument("localPath")!!))
                "pdfPageCount" -> {
                    ParcelFileDescriptor.open(File(call.argument<String>("localPath")!!), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                        PdfRenderer(fd).use { ok(r, it.pageCount) }
                    }
                }
                "pdfRenderPage" -> ok(
                    r, renderPdf(call.argument("localPath")!!, call.argument("page")!!, call.argument("width")!!)
                )
                else -> main.post { r.notImplemented() }
            }
        } catch (e: Throwable) {
            fail(r, e)
        }
    }

    private fun listUploads(): List<Map<String, Any?>> {
        val wm = WorkManager.getInstance(context)
        return uploads.all().map { o ->
            var state = o.optString("state")
            if (state == "queued" || state == "running") {
                val infos = try { wm.getWorkInfosForUniqueWork("upload-${o.getString("id")}").get() } catch (_: Exception) { emptyList() }
                // Après une reprise, l'ancienne tâche (annulée) et la nouvelle coexistent :
                // on privilégie celle qui tourne ou qui attend.
                val wi = infos.firstOrNull { it.state == WorkInfo.State.RUNNING }
                    ?: infos.firstOrNull { it.state == WorkInfo.State.ENQUEUED || it.state == WorkInfo.State.BLOCKED }
                    ?: infos.lastOrNull()
                state = when (wi?.state) {
                    WorkInfo.State.RUNNING -> "running"
                    WorkInfo.State.ENQUEUED, WorkInfo.State.BLOCKED -> "queued"
                    WorkInfo.State.SUCCEEDED -> "succeeded"
                    WorkInfo.State.FAILED -> if (state == "running") "failed" else state
                    WorkInfo.State.CANCELLED -> "cancelled"
                    null -> "failed"
                }
            }
            mapOf(
                "id" to o.getString("id"),
                "nasId" to o.getString("nasId"),
                "share" to o.getString("share"),
                "dir" to o.getString("dir"),
                "name" to o.getString("name"),
                "total" to o.optLong("total"),
                "done" to o.optLong("done"),
                "state" to state,
                "error" to (if (o.has("error")) o.getString("error") else if (state == "failed") "UNKNOWN" else null)
            )
        }
    }

    private fun saveToDownloads(localPath: String, name: String): String {
        val src = File(localPath)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, name)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Mes NAS")
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: throw SmbError("NO_SPACE", "Impossible de créer le fichier")
            resolver.openOutputStream(uri)!!.use { out -> src.inputStream().use { it.copyTo(out, 1024 * 1024) } }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            "Téléchargements/Mes NAS/$name"
        } else {
            // Android 8–9 : dossier de l'appli (aucune permission requise).
            val dir = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)!!
            val out = File(dir, name)
            src.copyTo(out, overwrite = true)
            out.absolutePath
        }
    }

    private fun convertToJpeg(localPath: String): String? {
        val src = File(localPath)
        val bmp: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(src)) { d, info, _ ->
                    val max = maxOf(info.size.width, info.size.height)
                    if (max > 4096) {
                        val s = 4096f / max
                        d.setTargetSize((info.size.width * s).toInt(), (info.size.height * s).toInt())
                    }
                    d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                }
            } catch (_: Exception) { null }
        } else BitmapFactory.decodeFile(localPath)
        bmp ?: return null
        val out = File(context.cacheDir, "conv_${src.nameWithoutExtension}_${System.nanoTime()}.jpg")
        FileOutputStream(out).use { bmp.compress(Bitmap.CompressFormat.JPEG, 90, it) }
        bmp.recycle()
        return out.absolutePath
    }

    private fun renderPdf(localPath: String, page: Int, width: Int): ByteArray {
        ParcelFileDescriptor.open(File(localPath), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            PdfRenderer(fd).use { renderer ->
                renderer.openPage(page).use { pg ->
                    val w = width.coerceIn(200, 3000)
                    val h = (w.toFloat() * pg.height / pg.width).toInt().coerceAtLeast(1)
                    val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                    bmp.eraseColor(Color.WHITE)
                    pg.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    val bos = ByteArrayOutputStream()
                    bmp.compress(Bitmap.CompressFormat.PNG, 100, bos)
                    bmp.recycle()
                    return bos.toByteArray()
                }
            }
        }
    }

    companion object {
        private const val HANDLED = "fr.mesnas.share_handled"
    }
}
