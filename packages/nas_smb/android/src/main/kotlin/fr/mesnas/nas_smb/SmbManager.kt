package fr.mesnas.nas_smb

import com.hierynomus.msdtyp.AccessMask
import com.hierynomus.msfscc.FileAttributes
import com.hierynomus.mssmb2.SMB2CreateDisposition
import com.hierynomus.mssmb2.SMB2Dialect
import com.hierynomus.mssmb2.SMB2ShareAccess
import com.hierynomus.mssmb2.SMBApiException
import com.hierynomus.protocol.commons.EnumWithValue
import com.hierynomus.security.bc.BCSecurityProvider
import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.SmbConfig
import com.hierynomus.smbj.auth.AuthenticationContext
import com.hierynomus.smbj.connection.Connection
import com.hierynomus.smbj.session.Session
import com.hierynomus.smbj.share.DiskShare
import com.hierynomus.smbj.share.File
import com.rapid7.client.dcerpc.mssrvs.ServerService
import com.rapid7.client.dcerpc.transport.SMBTransportFactories
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.EnumSet
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class SmbError(val code: String, message: String? = null) : Exception(message ?: code)

/**
 * Pool de connexions SMB 2/3 (smbj), une session par NAS, un DiskShare par partage.
 * Thread-safe. En cas de coupure (changement Wi-Fi/4G, veille…), la session
 * est recréée automatiquement et l'opération rejouée une fois.
 */
object SmbManager {

    lateinit var credentials: CredentialStore

    fun isInitialized() = ::credentials.isInitialized

    internal val config: SmbConfig = SmbConfig.builder()
        // SMB 2.0.2 à 3.1.1 uniquement. SMB1 n'est pas implémenté par smbj.
        .withDialects(
            SMB2Dialect.SMB_3_1_1,
            SMB2Dialect.SMB_3_0_2,
            SMB2Dialect.SMB_3_0,
            SMB2Dialect.SMB_2_1,
            SMB2Dialect.SMB_2_0_2
        )
        // Voir build.gradle.kts : contourne le fournisseur "BC" amputé d'Android.
        .withSecurityProvider(BCSecurityProvider())
        .withTimeout(30, TimeUnit.SECONDS)
        .withSoTimeout(45, TimeUnit.SECONDS)
        .withMultiProtocolNegotiate(false)
        .build()

    private val client = SMBClient(config)

    private class Conn(val connection: Connection, val session: Session) {
        val shares = ConcurrentHashMap<String, DiskShare>()
        fun alive() = connection.isConnected
    }

    private val conns = ConcurrentHashMap<String, Conn>()
    private val locks = ConcurrentHashMap<String, Any>()

    private fun lockFor(nasId: String) = locks.getOrPut(nasId) { Any() }

    private fun creds(nasId: String) =
        credentials.load(nasId) ?: throw SmbError("NO_CREDENTIALS")

    private fun conn(nasId: String): Conn = synchronized(lockFor(nasId)) {
        conns[nasId]?.takeIf { it.alive() }?.let { return it }
        drop(nasId)
        val c = creds(nasId)
        val connection = client.connect(c.host)
        try {
            val auth = AuthenticationContext(c.username, c.password.toCharArray(), c.domain.ifEmpty { null })
            val session = connection.authenticate(auth)
            Conn(connection, session).also { conns[nasId] = it }
        } catch (e: Exception) {
            try { connection.close(true) } catch (_: Exception) {}
            throw e
        }
    }

    private fun share(nasId: String, name: String): DiskShare {
        val c = conn(nasId)
        synchronized(lockFor(nasId)) {
            c.shares[name]?.takeIf { it.isConnected }?.let { return it }
            val s = c.session.connectShare(name) as? DiskShare
                ?: throw SmbError("NOT_FOUND", "Ce partage n'est pas un dossier")
            c.shares[name] = s
            return s
        }
    }

    fun drop(nasId: String) {
        conns.remove(nasId)?.let {
            try { it.connection.close(true) } catch (_: Exception) {}
        }
    }

    fun resetAll() {
        conns.keys.toList().forEach { drop(it) }
    }

    /** Exécute [block] ; en cas de coupure réseau, reconnecte et réessaie une fois. */
    fun <T> withShare(nasId: String, shareName: String, block: (DiskShare) -> T): T {
        return try {
            block(share(nasId, shareName))
        } catch (e: Exception) {
            if (errorCode(e) == "UNREACHABLE") {
                drop(nasId)
                block(share(nasId, shareName))
            } else throw e
        }
    }

    fun connect(nasId: String) {
        try {
            conn(nasId)
        } catch (e: Exception) {
            if (errorCode(e) == "UNREACHABLE") {
                drop(nasId)
                conn(nasId)
            } else throw e
        }
    }

    // ---------- Chemins ----------

    /** "/Photos/2024/" -> "Photos\2024" (format attendu par smbj). */
    fun p(path: String): String = path.trim('/', '\\').replace('/', '\\')

    fun join(dir: String, name: String): String {
        val d = dir.trim('/')
        return if (d.isEmpty()) name else "$d/$name"
    }

    // ---------- Opérations ----------

    fun listShares(nasId: String): List<String> {
        val c = try { conn(nasId) } catch (e: Exception) {
            if (errorCode(e) == "UNREACHABLE") { drop(nasId); conn(nasId) } else throw e
        }
        val transport = SMBTransportFactories.SRVSVC.getTransport(c.session)
        val srv = ServerService(transport)
        return srv.shares1
            .filter { (it.type and 0xFFFF) == 0 } // STYPE_DISKTREE
            .map { it.netName }
            .filter { !it.endsWith("$") }
            .sortedBy { it.lowercase() }
    }

    fun list(nasId: String, shareName: String, path: String): List<Map<String, Any?>> =
        withShare(nasId, shareName) { s ->
            s.list(p(path)).filter { it.fileName != "." && it.fileName != ".." }.map {
                mapOf(
                    "name" to it.fileName,
                    "isDir" to EnumWithValue.EnumUtils.isSet(it.fileAttributes, FileAttributes.FILE_ATTRIBUTE_DIRECTORY),
                    "size" to it.endOfFile,
                    "modified" to it.lastWriteTime.toEpochMillis()
                )
            }
        }

    fun stat(nasId: String, shareName: String, path: String): Map<String, Any?>? =
        withShare(nasId, shareName) { s ->
            try {
                val info = s.getFileInformation(p(path))
                mapOf(
                    "name" to path.trim('/').substringAfterLast('/'),
                    "isDir" to info.standardInformation.isDirectory,
                    "size" to info.standardInformation.endOfFile,
                    "modified" to info.basicInformation.lastWriteTime.toEpochMillis()
                )
            } catch (e: Exception) {
                if (errorCode(e) == "NOT_FOUND") null else throw e
            }
        }

    fun mkdir(nasId: String, shareName: String, path: String) =
        withShare(nasId, shareName) { s -> s.mkdir(p(path)) }

    fun freeSpace(nasId: String, shareName: String): Long =
        withShare(nasId, shareName) { s ->
            try { s.shareInformation.freeSpace } catch (_: Exception) { -1L }
        }

    // ---------- Lecture par handle ----------

    private class ReadHandle(val nasId: String, val share: String, val path: String) {
        @Volatile var file: File? = null
    }

    private val handles = ConcurrentHashMap<Int, ReadHandle>()
    private val nextHandle = AtomicInteger(1)

    private fun openFileForRead(nasId: String, shareName: String, path: String): File =
        withShare(nasId, shareName) { s ->
            s.openFile(
                p(path),
                EnumSet.of(AccessMask.GENERIC_READ),
                null,
                SMB2ShareAccess.ALL,
                SMB2CreateDisposition.FILE_OPEN,
                null
            )
        }

    fun openRead(nasId: String, shareName: String, path: String): Int {
        val h = ReadHandle(nasId, shareName, path)
        h.file = openFileForRead(nasId, shareName, path)
        val id = nextHandle.getAndIncrement()
        handles[id] = h
        return id
    }

    fun read(handle: Int, offset: Long, length: Int): ByteArray {
        val h = handles[handle] ?: throw SmbError("NOT_FOUND", "Handle fermé")
        return try {
            readFully(h.file!!, offset, length)
        } catch (e: Exception) {
            if (errorCode(e) != "UNREACHABLE") throw e
            // Reconnexion transparente (ex. passage Wi-Fi -> 4G pendant une vidéo).
            drop(h.nasId)
            h.file = openFileForRead(h.nasId, h.share, h.path)
            readFully(h.file!!, offset, length)
        }
    }

    private fun readFully(f: File, offset: Long, length: Int): ByteArray {
        val buf = ByteArray(length)
        var got = 0
        while (got < length) {
            val n = f.read(buf, offset + got, got, length - got)
            if (n <= 0) break
            got += n
        }
        return if (got == length) buf else buf.copyOf(got)
    }

    fun closeRead(handle: Int) {
        handles.remove(handle)?.file?.let { try { it.close() } catch (_: Exception) {} }
    }

    // ---------- Écriture ----------

    fun openForWrite(s: DiskShare, path: String, truncate: Boolean): File =
        s.openFile(
            p(path),
            EnumSet.of(AccessMask.GENERIC_WRITE, AccessMask.GENERIC_READ),
            EnumSet.of(FileAttributes.FILE_ATTRIBUTE_NORMAL),
            SMB2ShareAccess.ALL,
            if (truncate) SMB2CreateDisposition.FILE_OVERWRITE_IF else SMB2CreateDisposition.FILE_OPEN_IF,
            null
        )

    fun writeAt(nasId: String, shareName: String, path: String, offset: Long, data: ByteArray) =
        withShare(nasId, shareName) { s ->
            openForWrite(s, path, truncate = false).use { f ->
                f.write(data, offset, 0, data.size)
            }
        }

    fun rename(nasId: String, shareName: String, from: String, to: String, replace: Boolean) =
        withShare(nasId, shareName) { s -> renameIn(s, from, to, replace) }

    /** Renomme ou déplace (dans le même partage) un fichier OU un dossier. */
    fun renameIn(s: DiskShare, from: String, to: String, replace: Boolean) {
        if (p(from).isEmpty()) throw SmbError("UNSUPPORTED", "Impossible de renommer la racine")
        s.open(
            p(from),
            EnumSet.of(AccessMask.DELETE, AccessMask.FILE_READ_ATTRIBUTES),
            null,
            SMB2ShareAccess.ALL,
            SMB2CreateDisposition.FILE_OPEN,
            null
        ).use { e -> e.rename(p(to), replace) }
    }

    /**
     * Suppression demandée explicitement par l'utilisateur (après confirmation).
     * Sur Synology/QNAP, l'élément part dans la corbeille réseau si elle est activée.
     */
    fun delete(nasId: String, shareName: String, path: String, isDir: Boolean) {
        if (p(path).isEmpty()) throw SmbError("UNSUPPORTED", "Impossible de supprimer la racine")
        withShare(nasId, shareName) { s ->
            if (isDir) s.rmdir(p(path), true) else s.rm(p(path))
        }
    }

    /** Ne supprime QUE nos fichiers temporaires d'envoi. */
    fun removeTempFile(nasId: String, shareName: String, path: String) {
        if (!path.endsWith(".mesnas-part")) throw SmbError("UNSUPPORTED", "Suppression interdite")
        withShare(nasId, shareName) { s ->
            if (s.fileExists(p(path))) s.rm(p(path))
        }
    }

    // ---------- Erreurs ----------

    private val authStatuses = setOf(
        "STATUS_LOGON_FAILURE", "STATUS_WRONG_PASSWORD", "STATUS_ACCOUNT_DISABLED",
        "STATUS_ACCOUNT_RESTRICTION", "STATUS_PASSWORD_EXPIRED", "STATUS_ACCOUNT_LOCKED_OUT",
        "STATUS_NO_SUCH_USER", "STATUS_PASSWORD_MUST_CHANGE", "STATUS_ACCOUNT_EXPIRED",
        "STATUS_LOGON_TYPE_NOT_GRANTED"
    )
    private val notFoundStatuses = setOf(
        "STATUS_OBJECT_NAME_NOT_FOUND", "STATUS_OBJECT_PATH_NOT_FOUND",
        "STATUS_BAD_NETWORK_NAME", "STATUS_NO_SUCH_FILE", "STATUS_NOT_FOUND",
        "STATUS_OBJECT_PATH_SYNTAX_BAD", "STATUS_DELETE_PENDING"
    )
    private val spaceStatuses = setOf("STATUS_DISK_FULL", "STATUS_QUOTA_EXCEEDED")

    fun errorCode(e: Throwable): String {
        var t: Throwable? = e
        var depth = 0
        while (t != null && depth < 10) {
            when (t) {
                is SmbError -> return t.code
                is SMBApiException -> {
                    val n = t.status.name
                    return when {
                        n in authStatuses -> "AUTH_FAILED"
                        n == "STATUS_ACCESS_DENIED" || n == "STATUS_NETWORK_ACCESS_DENIED" -> "ACCESS_DENIED"
                        n in spaceStatuses -> "NO_SPACE"
                        n in notFoundStatuses -> "NOT_FOUND"
                        n == "STATUS_OBJECT_NAME_COLLISION" -> "EXISTS"
                        n == "STATUS_NETWORK_NAME_DELETED" || n == "STATUS_USER_SESSION_DELETED" ||
                            n == "STATUS_CONNECTION_DISCONNECTED" -> "UNREACHABLE"
                        else -> "UNKNOWN"
                    }
                }
                is ConnectException, is NoRouteToHostException, is SocketTimeoutException,
                is UnknownHostException, is SocketException -> return "UNREACHABLE"
                is com.hierynomus.protocol.transport.TransportException -> return "UNREACHABLE"
                is java.util.concurrent.TimeoutException -> return "UNREACHABLE"
            }
            if (t.cause == null && t is IOException) return "UNREACHABLE"
            t = t.cause
            depth++
        }
        return "UNKNOWN"
    }
}
