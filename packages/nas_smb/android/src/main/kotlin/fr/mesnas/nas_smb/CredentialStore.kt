package fr.mesnas.nas_smb

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Identifiants chiffrés en AES-256-GCM avec une clé non exportable de
 * l'Android Keystore. Le fichier chiffré est exclu des sauvegardes
 * (voir res/xml de l'appli) ; de toute façon la clé ne quitte jamais
 * l'appareil, donc une copie du fichier serait illisible ailleurs.
 *
 * Rien n'est jamais écrit dans les logs.
 */
class CredentialStore(context: Context) {

    data class Creds(val host: String, val username: String, val password: String, val domain: String)

    private val prefs = context.getSharedPreferences("mesnas_secure", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return gen.generateKey()
    }

    @Synchronized
    fun save(nasId: String, c: Creds) {
        val json = JSONObject()
            .put("host", c.host)
            .put("username", c.username)
            .put("password", c.password)
            .put("domain", c.domain)
            .toString()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val ct = cipher.doFinal(json.toByteArray(Charsets.UTF_8))
        val blob = cipher.iv + ct
        prefs.edit().putString(nasId, Base64.encodeToString(blob, Base64.NO_WRAP)).apply()
    }

    @Synchronized
    fun load(nasId: String): Creds? {
        val b64 = prefs.getString(nasId, null) ?: return null
        return try {
            val blob = Base64.decode(b64, Base64.NO_WRAP)
            val iv = blob.copyOfRange(0, 12)
            val ct = blob.copyOfRange(12, blob.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
            val o = JSONObject(String(cipher.doFinal(ct), Charsets.UTF_8))
            Creds(o.getString("host"), o.getString("username"), o.getString("password"), o.optString("domain", ""))
        } catch (e: Exception) {
            // Clé perdue (ex. réinitialisation du verrouillage) : on oublie l'entrée.
            null
        }
    }

    @Synchronized
    fun delete(nasId: String) {
        prefs.edit().remove(nasId).apply()
    }

    companion object {
        private const val ALIAS = "mesnas_credentials_key"
    }
}
