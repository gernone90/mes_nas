package fr.mesnas.nas_smb

import android.annotation.SuppressLint
import android.app.Activity
import android.app.AlertDialog
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.net.Uri
import android.net.http.SslError
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import java.security.MessageDigest

/**
 * Interface d'administration du NAS (DSM / QTS) dans l'appli.
 *
 * Certificat : les NAS utilisent souvent un certificat auto-signé. On ne
 * l'accepte que pour l'hôte du NAS configuré, et seulement après accord
 * explicite de l'utilisateur (empreinte SHA-256 affichée), mémorisé le temps
 * de la session. Tout autre site présentant un certificat invalide est refusé.
 * L'appli ne mémorise aucun identifiant d'administration.
 */
class AdminWebActivity : Activity() {

    private lateinit var web: WebView
    private lateinit var progress: ProgressBar
    private lateinit var titleView: TextView
    private var allowedHost: String = ""

    private fun dp(v: Int) =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v.toFloat(), resources.displayMetrics).toInt()

    private val dark get() =
        (resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val url = intent.getStringExtra(EXTRA_URL) ?: run { finish(); return }
        allowedHost = intent.getStringExtra(EXTRA_HOST)?.lowercase() ?: ""
        val title = intent.getStringExtra(EXTRA_TITLE) ?: "Administration"

        val bg = if (dark) Color.rgb(24, 26, 36) else Color.rgb(53, 87, 197)
        val fg = Color.WHITE

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(bg)
        }

        val bar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(4), dp(4), dp(4), dp(4))
        }
        fun button(label: String, desc: String, onClick: () -> Unit) = TextView(this).apply {
            text = label
            contentDescription = desc
            setTextColor(fg)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 22f)
            gravity = Gravity.CENTER
            minWidth = dp(48); minHeight = dp(48)
            isClickable = true
            setOnClickListener { onClick() }
            val outValue = TypedValue()
            context.theme.resolveAttribute(android.R.attr.selectableItemBackgroundBorderless, outValue, true)
            setBackgroundResource(outValue.resourceId)
        }
        titleView = TextView(this).apply {
            text = title
            setTextColor(fg)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            setPadding(dp(8), 0, dp(8), 0)
        }
        bar.addView(button("✕", "Fermer") { finish() })
        bar.addView(titleView, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
        bar.addView(button("‹", "Page précédente") { if (web.canGoBack()) web.goBack() })
        bar.addView(button("›", "Page suivante") { if (web.canGoForward()) web.goForward() })
        bar.addView(button("⟳", "Recharger") { web.reload() })

        progress = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            visibility = View.GONE
        }

        web = WebView(this)
        web.settings.apply {
            javaScriptEnabled = true // DSM et QTS sont des applis JavaScript
            domStorageEnabled = true
            builtInZoomControls = true
            displayZoomControls = false
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportMultipleWindows(false)
        }
        CookieManager.getInstance().setAcceptCookie(true)
        CookieManager.getInstance().setAcceptThirdPartyCookies(web, false)
        web.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView, newProgress: Int) {
                progress.progress = newProgress
                progress.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
            }

            override fun onReceivedTitle(view: WebView, t: String?) {
                if (!t.isNullOrBlank() && !t.startsWith("http")) titleView.text = t
            }
        }
        web.webViewClient = object : WebViewClient() {
            override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
                val host = Uri.parse(error.url).host?.lowercase() ?: ""
                if (host.isEmpty() || host != allowedHost) {
                    handler.cancel()
                    return
                }
                val fp = fingerprint(error)
                if (fp != null && fp in trustedThisSession) {
                    handler.proceed()
                    return
                }
                AlertDialog.Builder(this@AdminWebActivity)
                    .setTitle("Certificat du NAS non reconnu")
                    .setMessage(
                        "Le NAS ($host) utilise un certificat qui n'est pas signé par une autorité " +
                            "reconnue (c'est normal pour un certificat auto-signé).\n\n" +
                            "Empreinte SHA-256 :\n${fp ?: "inconnue"}\n\n" +
                            "Continuer uniquement si vous êtes sur votre propre réseau ou Tailscale."
                    )
                    .setNegativeButton("Annuler") { _, _ -> handler.cancel() }
                    .setPositiveButton("Continuer") { _, _ ->
                        if (fp != null) trustedThisSession.add(fp)
                        handler.proceed()
                    }
                    .setOnCancelListener { handler.cancel() }
                    .show()
            }
        }

        root.addView(bar, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT))
        root.addView(progress, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(3)))
        root.addView(web, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        setContentView(root)

        // Android 15+ : affichage bord à bord, on décale sous la barre d'état.
        root.setOnApplyWindowInsetsListener { v, insets ->
            @Suppress("DEPRECATION")
            v.setPadding(0, insets.systemWindowInsetTop, 0, insets.systemWindowInsetBottom)
            insets
        }

        if (savedInstanceState != null) web.restoreState(savedInstanceState) else web.loadUrl(url)
    }

    private fun fingerprint(error: SslError): String? = try {
        val cert = error.certificate
        val x509 = if (android.os.Build.VERSION.SDK_INT >= 29) cert.x509Certificate else null
        x509?.encoded?.let { der ->
            MessageDigest.getInstance("SHA-256").digest(der).joinToString(":") { "%02X".format(it) }
        }
    } catch (_: Exception) { null }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        web.saveState(outState)
    }

    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (web.canGoBack()) web.goBack() else @Suppress("DEPRECATION") super.onBackPressed()
    }

    override fun onDestroy() {
        (web.parent as? ViewGroup)?.removeView(web)
        web.destroy()
        super.onDestroy()
    }

    companion object {
        const val EXTRA_URL = "url"
        const val EXTRA_HOST = "host"
        const val EXTRA_TITLE = "title"

        /** Empreintes acceptées par l'utilisateur (jusqu'à la fermeture de l'appli). */
        val trustedThisSession = mutableSetOf<String>()
    }
}
