package fr.mesnas.nas_smb

import android.content.Context
import org.json.JSONObject

/**
 * Métadonnées des envois (sans aucun identifiant) persistées pour l'affichage,
 * la reprise après échec et la survie au redémarrage de l'appli.
 */
class UploadStore(context: Context) {
    private val prefs = context.getSharedPreferences("mesnas_uploads", Context.MODE_PRIVATE)

    @Synchronized fun get(id: String): JSONObject? =
        prefs.getString(id, null)?.let { JSONObject(it) }

    @Synchronized fun put(o: JSONObject) {
        prefs.edit().putString(o.getString("id"), o.toString()).apply()
    }

    @Synchronized fun update(id: String, f: (JSONObject) -> Unit): JSONObject? {
        val o = get(id) ?: return null
        f(o)
        put(o)
        return o
    }

    @Synchronized fun all(): List<JSONObject> =
        prefs.all.values.mapNotNull { (it as? String)?.let { s -> JSONObject(s) } }
            .sortedBy { it.optLong("created") }

    @Synchronized fun remove(id: String) {
        prefs.edit().remove(id).apply()
    }

    companion object {
        /** Nom temporaire stable (lié à l'id) : permet la reprise même si on renomme. */
        fun tempName(id: String) = ".$id.mesnas-part"
    }
}
