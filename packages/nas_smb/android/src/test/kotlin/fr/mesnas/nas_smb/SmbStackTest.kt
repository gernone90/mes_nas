package fr.mesnas.nas_smb

import com.hierynomus.smbj.SMBClient
import com.hierynomus.smbj.auth.AuthenticationContext
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Tests de la pile SMB (smbj + BouncyCastle, même configuration que l'appli),
 * exécutés sur le PC (JVM) :
 *   cd android ; .\gradlew :nas_smb:testReleaseUnitTest
 * Test réseau réel seulement si MESNAS_TEST_HOST est défini (ex. 192.168.1.102).
 * Il fait UNE tentative avec un utilisateur inexistant : aucun identifiant réel.
 */
class SmbStackTest {

    @Test
    fun closedPortIsUnreachable() {
        SMBClient(SmbManager.config).use { c ->
            try {
                c.connect("127.0.0.1", 1).close()
                throw AssertionError("la connexion aurait dû échouer")
            } catch (e: Exception) {
                assertEquals("UNREACHABLE", SmbManager.errorCode(e))
            }
        }
    }

    @Test
    fun liveNasNegotiatesSmb2or3AndRejectsUnknownUser() {
        val host = System.getenv("MESNAS_TEST_HOST") ?: return
        SMBClient(SmbManager.config).use { c ->
            c.connect(host).use { conn ->
                val dialect = conn.connectionContext.negotiatedProtocol.dialect
                println("NAS $host : dialecte négocié = $dialect")
                assert(dialect.name.startsWith("SMB_2") || dialect.name.startsWith("SMB_3"))
                try {
                    val s = conn.authenticate(
                        AuthenticationContext("mesnas-test-inexistant", "x".toCharArray(), null)
                    )
                    // Certains NAS acceptent un inconnu en "invité" : on le signale.
                    println("ATTENTION : session acceptée (invité ? ${s.isGuest}) — compte invité actif sur le NAS")
                } catch (e: Exception) {
                    println("Refus attendu : ${e.javaClass.simpleName} -> ${SmbManager.errorCode(e)}")
                    assertEquals("AUTH_FAILED", SmbManager.errorCode(e))
                }
            }
        }
    }
}
