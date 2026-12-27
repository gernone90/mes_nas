import CryptoKit
import Foundation
import UIKit
import WebKit

/// Interface d'administration du NAS (DSM / QTS) dans l'appli.
/// Certificat auto-signé : accepté uniquement pour l'hôte du NAS configuré,
/// après accord explicite de l'utilisateur (empreinte affichée), pour la session.
final class AdminWebViewController: UIViewController, WKNavigationDelegate {
    static var trustedThisSession = Set<String>()

    private let startURL: URL
    private let allowedHost: String
    private let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    private let progress = UIProgressView(progressViewStyle: .bar)
    private var observation: NSKeyValueObservation?
    private var titleObservation: NSKeyValueObservation?

    init(url: URL, allowedHost: String, title: String) {
        self.startURL = url
        self.allowedHost = allowedHost.lowercased()
        super.init(nibName: nil, bundle: nil)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) non utilisé") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground

        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        progress.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        view.addSubview(progress)
        NSLayoutConstraint.activate([
            progress.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progress.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .close, target: self, action: #selector(close))
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(barButtonSystemItem: .refresh, target: self, action: #selector(reload)),
            UIBarButtonItem(image: UIImage(systemName: "chevron.right"), style: .plain,
                            target: self, action: #selector(forward)),
            UIBarButtonItem(image: UIImage(systemName: "chevron.left"), style: .plain,
                            target: self, action: #selector(back)),
        ]

        observation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
            guard let self = self else { return }
            self.progress.progress = Float(wv.estimatedProgress)
            self.progress.isHidden = wv.estimatedProgress >= 1
        }
        titleObservation = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            if let t = wv.title, !t.isEmpty { self?.navigationItem.title = t }
        }
        webView.load(URLRequest(url: startURL))
    }

    @objc private func close() { dismiss(animated: true) }
    @objc private func reload() { webView.reload() }
    @objc private func back() { if webView.canGoBack { webView.goBack() } }
    @objc private func forward() { if webView.canGoForward { webView.goForward() } }

    func webView(_ webView: WKWebView,
                 didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        // Certificat valide : comportement normal.
        if SecTrustEvaluateWithError(trust, nil) {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let host = challenge.protectionSpace.host.lowercased()
        guard host == allowedHost else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let fp = Self.fingerprint(trust)
        if let fp = fp, Self.trustedThisSession.contains(fp) {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        let alert = UIAlertController(
            title: "Certificat du NAS non reconnu",
            message: "Le NAS (\(host)) utilise un certificat auto-signé.\n\nEmpreinte SHA-256 :\n\(fp ?? "inconnue")\n\nContinuer uniquement sur votre réseau ou via Tailscale.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in
            completionHandler(.cancelAuthenticationChallenge, nil)
        })
        alert.addAction(UIAlertAction(title: "Continuer", style: .default) { _ in
            if let fp = fp { Self.trustedThisSession.insert(fp) }
            completionHandler(.useCredential, URLCredential(trust: trust))
        })
        present(alert, animated: true)
    }

    private static func fingerprint(_ trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return nil }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    /// Présente l'écran par-dessus l'appli Flutter.
    static func present(url: URL, allowedHost: String, title: String) -> Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController
                ?? scenes.first?.windows.first?.rootViewController else { return false }
        var top = root
        while let p = top.presentedViewController { top = p }
        let nav = UINavigationController(
            rootViewController: AdminWebViewController(url: url, allowedHost: allowedHost, title: title))
        nav.modalPresentationStyle = .fullScreen
        top.present(nav, animated: true)
        return true
    }
}
