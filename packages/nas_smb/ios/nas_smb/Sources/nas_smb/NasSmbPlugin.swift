import AMSMB2
import Flutter
import Foundation
import PDFKit
import Security
import UIKit

// MARK: - Erreurs normalisées (mêmes codes que l'implémentation Android)

struct SmbFailure: Error {
    let code: String
    let detail: String?
    init(_ code: String, _ detail: String? = nil) {
        self.code = code
        self.detail = detail
    }
}

/// Traduit les erreurs AMSMB2 / libsmb2 (POSIX) en codes communs.
func errorCode(_ error: Error, duringConnect: Bool = false) -> String {
    if let f = error as? SmbFailure { return f.code }
    let ns = error as NSError
    let text = "\(error) \(ns.localizedDescription) \(ns.userInfo)".uppercased()
    if text.contains("LOGON_FAILURE") || text.contains("WRONG_PASSWORD")
        || text.contains("ACCOUNT_") || text.contains("PASSWORD_EXPIRED")
        || text.contains("NO_SUCH_USER") {
        return "AUTH_FAILED"
    }
    if text.contains("BAD_NETWORK_NAME") { return "NOT_FOUND" }
    var code: Int32 = 0
    if let p = error as? POSIXError {
        code = p.code.rawValue
    } else if ns.domain == NSPOSIXErrorDomain {
        code = Int32(ns.code)
    } else if ns.domain == NSURLErrorDomain {
        return "UNREACHABLE"
    }
    switch code {
    case EACCES, EPERM, EAUTH:
        return duringConnect ? "AUTH_FAILED" : "ACCESS_DENIED"
    case ENOENT, ENOTDIR:
        return "NOT_FOUND"
    case EEXIST:
        return "EXISTS"
    case ENOSPC, EDQUOT:
        return "NO_SPACE"
    case ECONNREFUSED, ETIMEDOUT, EHOSTUNREACH, ENETUNREACH, ECONNRESET, ENOTCONN,
         EPIPE, ENETDOWN, EHOSTDOWN, ECONNABORTED, EIO, ENETRESET, EBADF:
        return "UNREACHABLE"
    default:
        return "UNKNOWN"
    }
}

// MARK: - Identifiants dans le Trousseau iOS

struct Creds: Codable {
    let host: String
    let username: String
    let password: String
    let domain: String
}

/// Trousseau, accessibilité "AfterFirstUnlockThisDeviceOnly" :
/// jamais synchronisé iCloud, jamais restauré sur un autre appareil
/// (donc exclu des sauvegardes au sens utile du terme).
enum Keychain {
    static let service = "fr.mesnas.credentials"

    static func save(_ nasId: String, _ c: Creds) throws {
        let data = try JSONEncoder().encode(c)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nasId,
        ]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let st = SecItemAdd(add as CFDictionary, nil)
        if st != errSecSuccess { throw SmbFailure("UNKNOWN", "Trousseau \(st)") }
    }

    static func load(_ nasId: String) -> Creds? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nasId,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return try? JSONDecoder().decode(Creds.self, from: data)
    }

    static func delete(_ nasId: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nasId,
        ]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Pool de connexions AMSMB2

/// Un SMB2Manager par (NAS, partage). Reconnexion automatique après coupure.
actor SmbPool {
    static let shared = SmbPool()
    private var managers: [String: SMB2Manager] = [:]

    private func makeManager(_ nasId: String) throws -> SMB2Manager {
        guard let c = Keychain.load(nasId) else { throw SmbFailure("NO_CREDENTIALS") }
        guard let url = URL(string: "smb://\(c.host)"),
              let m = SMB2Manager(
                url: url,
                domain: c.domain,
                credential: URLCredential(user: c.username, password: c.password, persistence: .forSession)
              ) else {
            throw SmbFailure("UNREACHABLE", "Adresse invalide")
        }
        m.timeout = 30
        return m
    }

    func manager(_ nasId: String, _ share: String) async throws -> SMB2Manager {
        let key = "\(nasId)|\(share)"
        if let m = managers[key] { return m }
        let m = try makeManager(nasId)
        do {
            try await m.connectShare(name: share)
        } catch {
            throw SmbFailure(errorCode(error, duringConnect: true))
        }
        managers[key] = m
        return m
    }

    /// Manager non attaché à un partage (énumération des partages, test).
    func rootManager(_ nasId: String) throws -> SMB2Manager {
        try makeManager(nasId)
    }

    func drop(_ nasId: String) async {
        for (k, m) in managers where k.hasPrefix("\(nasId)|") {
            managers[k] = nil
            try? await m.disconnectShare(gracefully: false)
        }
    }

    func dropAll() async {
        let all = managers
        managers = [:]
        for (_, m) in all { try? await m.disconnectShare(gracefully: false) }
    }
}

/// Exécute une opération ; en cas de coupure réseau : reconnexion + 1 nouvel essai.
func withShare<T>(_ nasId: String, _ share: String, _ op: (SMB2Manager) async throws -> T) async throws -> T {
    do {
        return try await op(try await SmbPool.shared.manager(nasId, share))
    } catch {
        if errorCode(error) == "UNREACHABLE" {
            await SmbPool.shared.drop(nasId)
            return try await op(try await SmbPool.shared.manager(nasId, share))
        }
        throw error
    }
}

func smbPath(_ p: String) -> String {
    let t = p.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    return "/" + t
}

func entryMap(_ attrs: [URLResourceKey: Any], fallbackName: String? = nil) -> [String: Any?] {
    let name = (attrs[.nameKey] as? String) ?? fallbackName ?? ""
    let isDir = (attrs[.isDirectoryKey] as? Bool) ?? false
    let size = (attrs[.fileSizeKey] as? NSNumber)?.int64Value ?? 0
    let date = attrs[.contentModificationDateKey] as? Date
    return [
        "name": name,
        "isDir": isDir,
        "size": size,
        "modified": date.map { Int64($0.timeIntervalSince1970 * 1000) } as Any?,
    ]
}

// MARK: - Plugin

private struct ReadHandle {
    let nasId: String
    let share: String
    let path: String
}

public class NasSmbPlugin: NSObject, FlutterPlugin {
    private var handles: [Int: ReadHandle] = [:]
    private var nextHandle = 1
    private let lock = NSLock()
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(name: "fr.mesnas/smb", binaryMessenger: registrar.messenger())
        let instance = NasSmbPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    private func reply(_ result: @escaping FlutterResult, _ value: Any?) {
        DispatchQueue.main.async { result(value) }
    }

    private func fail(_ result: @escaping FlutterResult, _ error: Error) {
        let code = errorCode(error)
        // Message générique : ne contient jamais d'identifiant.
        DispatchQueue.main.async {
            result(FlutterError(code: code, message: (error as? SmbFailure)?.detail, details: nil))
        }
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let a = (call.arguments as? [String: Any]) ?? [:]
        let nasId = a["nasId"] as? String ?? ""
        let share = a["share"] as? String ?? ""
        let path = a["path"] as? String ?? ""

        switch call.method {
        case "saveCredentials":
            do {
                try Keychain.save(nasId, Creds(
                    host: (a["host"] as? String ?? "").trimmingCharacters(in: .whitespaces),
                    username: a["username"] as? String ?? "",
                    password: a["password"] as? String ?? "",
                    domain: a["domain"] as? String ?? ""))
                Task { await SmbPool.shared.drop(nasId); self.reply(result, nil) }
            } catch { fail(result, error) }
            return
        case "loadCredentials":
            if let c = Keychain.load(nasId) {
                result(["host": c.host, "username": c.username, "password": c.password, "domain": c.domain])
            } else {
                result(nil)
            }
            return
        case "deleteCredentials":
            Keychain.delete(nasId)
            Task { await SmbPool.shared.drop(nasId); self.reply(result, nil) }
            return
        case "openTailscale":
            // Tailscale ne documente pas de schéma d'URL : on essaie, sinon App Store.
            if let url = URL(string: "tailscale://") {
                UIApplication.shared.open(url, options: [:]) { ok in
                    if !ok, let store = URL(string: "https://apps.apple.com/app/tailscale/id1470499037") {
                        UIApplication.shared.open(store)
                    }
                    result(ok)
                }
            } else {
                result(false)
            }
            return
        case "openUrl":
            guard let s = a["url"] as? String, s.hasPrefix("https://"), let url = URL(string: s) else {
                result(false)
                return
            }
            UIApplication.shared.open(url, options: [:]) { ok in result(ok) }
            return
        case "openAdmin":
            guard let s = a["url"] as? String, let url = URL(string: s) else {
                result(FlutterError(code: "UNSUPPORTED", message: "Adresse invalide", details: nil))
                return
            }
            let ok = AdminWebViewController.present(
                url: url,
                allowedHost: a["allowedHost"] as? String ?? "",
                title: a["title"] as? String ?? "Administration")
            result(ok ? nil : FlutterError(code: "UNKNOWN", message: nil, details: nil))
            return
        case "beginBackgroundTask":
            if bgTask == .invalid {
                bgTask = UIApplication.shared.beginBackgroundTask(withName: "mesnas-upload") { [weak self] in
                    guard let self = self else { return }
                    UIApplication.shared.endBackgroundTask(self.bgTask)
                    self.bgTask = .invalid
                }
            }
            result(nil)
            return
        case "endBackgroundTask":
            if bgTask != .invalid {
                UIApplication.shared.endBackgroundTask(bgTask)
                bgTask = .invalid
            }
            result(nil)
            return
        case "takeSharedFiles", "listUploads":
            result([])
            return
        case "requestNotificationPermission", "clearFinishedUploads":
            result(nil)
            return
        case "enqueueUpload", "cancelUpload", "retryUpload":
            // Sur iOS, les envois sont pilotés côté Dart (voir transfers.dart).
            result(FlutterError(code: "UNSUPPORTED", message: nil, details: nil))
            return
        default:
            break
        }

        Task.detached(priority: .userInitiated) {
            do {
                let v = try await self.runAsync(call.method, a, nasId, share, path)
                self.reply(result, v)
            } catch let e as NotImplemented {
                _ = e
                DispatchQueue.main.async { result(FlutterMethodNotImplemented) }
            } catch {
                self.fail(result, error)
            }
        }
    }

    private struct NotImplemented: Error {}

    private func runAsync(_ method: String, _ a: [String: Any], _ nasId: String,
                          _ share: String, _ path: String) async throws -> Any? {
        switch method {
        case "connect":
            let m = try await SmbPool.shared.rootManager(nasId)
            do {
                _ = try await m.listShares()
            } catch {
                throw SmbFailure(errorCode(error, duringConnect: true))
            }
            return nil

        case "resetConnections":
            await SmbPool.shared.dropAll()
            return nil

        case "listShares":
            let m = try await SmbPool.shared.rootManager(nasId)
            do {
                let shares = try await m.listShares(enumerateHidden: false)
                return shares.map { $0.name }
                    .filter { !$0.hasSuffix("$") }
                    .sorted { $0.lowercased() < $1.lowercased() }
            } catch {
                throw SmbFailure(errorCode(error, duringConnect: true))
            }

        case "list":
            return try await withShare(nasId, share) { m in
                let items = try await m.contentsOfDirectory(atPath: smbPath(path), recursive: false)
                return items.map { entryMap($0) }
                    .filter { ($0["name"] as? String).map { $0 != "." && $0 != ".." } ?? false }
            }

        case "stat":
            return try await withShare(nasId, share) { m -> [String: Any?]? in
                do {
                    let attrs = try await m.attributesOfItem(atPath: smbPath(path))
                    let name = path.split(separator: "/").last.map(String.init) ?? path
                    return entryMap(attrs, fallbackName: name)
                } catch {
                    if errorCode(error) == "NOT_FOUND" { return nil }
                    throw error
                }
            }

        case "mkdir":
            try await withShare(nasId, share) { m in
                try await m.createDirectory(atPath: smbPath(path))
            }
            return nil

        case "freeSpace":
            return try await withShare(nasId, share) { m -> Int64 in
                let attrs = try? await m.attributesOfFileSystem(forPath: "/")
                return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? -1
            }

        case "openRead":
            // Vérifie que le fichier existe, puis mémorise le chemin.
            _ = try await withShare(nasId, share) { m in
                try await m.attributesOfItem(atPath: smbPath(path))
            }
            lock.lock()
            let id = nextHandle
            nextHandle += 1
            handles[id] = ReadHandle(nasId: nasId, share: share, path: path)
            lock.unlock()
            return id

        case "read":
            let id = (a["handle"] as? NSNumber)?.intValue ?? 0
            let offset = (a["offset"] as? NSNumber)?.int64Value ?? 0
            let length = (a["length"] as? NSNumber)?.int64Value ?? 0
            lock.lock()
            let h = handles[id]
            lock.unlock()
            guard let h = h else { throw SmbFailure("NOT_FOUND") }
            let data = try await withShare(h.nasId, h.share) { m in
                try await m.contents(atPath: smbPath(h.path), range: offset..<(offset + length))
            }
            return FlutterStandardTypedData(bytes: data)

        case "closeRead":
            let id = (a["handle"] as? NSNumber)?.intValue ?? 0
            lock.lock()
            handles[id] = nil
            lock.unlock()
            return nil

        case "writeAt":
            let offset = (a["offset"] as? NSNumber)?.int64Value ?? 0
            guard let data = (a["data"] as? FlutterStandardTypedData)?.data else {
                throw SmbFailure("UNKNOWN", "Données manquantes")
            }
            try await withShare(nasId, share) { m in
                if offset == 0 {
                    try await m.write(data: data, toPath: smbPath(path), progress: nil)
                } else {
                    try await m.append(data: data, toPath: smbPath(path), offset: offset, progress: nil)
                }
            }
            return nil

        case "rename":
            let from = a["from"] as? String ?? ""
            let to = a["to"] as? String ?? ""
            let replace = a["replace"] as? Bool ?? false
            try await withShare(nasId, share) { m in
                let exists: Bool
                do {
                    _ = try await m.attributesOfItem(atPath: smbPath(to))
                    exists = true
                } catch {
                    if errorCode(error) != "NOT_FOUND" { throw error }
                    exists = false
                }
                if exists {
                    // Remplacement uniquement après confirmation de l'utilisateur (côté Dart).
                    guard replace else { throw SmbFailure("EXISTS") }
                    try await m.removeFile(atPath: smbPath(to))
                }
                try await m.moveItem(atPath: smbPath(from), toPath: smbPath(to))
            }
            return nil

        case "delete":
            // Suppression demandée explicitement par l'utilisateur (après confirmation).
            guard smbPath(path) != "/" else {
                throw SmbFailure("UNSUPPORTED", "Impossible de supprimer la racine")
            }
            let isDir = a["isDir"] as? Bool ?? false
            try await withShare(nasId, share) { m in
                if isDir {
                    try await m.removeDirectory(atPath: smbPath(path), recursive: true)
                } else {
                    try await m.removeFile(atPath: smbPath(path))
                }
            }
            return nil

        case "removeTempFile":
            guard path.hasSuffix(".mesnas-part") else {
                throw SmbFailure("UNSUPPORTED", "Suppression interdite")
            }
            try await withShare(nasId, share) { m in
                do {
                    try await m.removeFile(atPath: smbPath(path))
                } catch {
                    if errorCode(error) != "NOT_FOUND" { throw error }
                }
            }
            return nil

        case "saveToDownloads":
            return try saveToDownloads(a["localPath"] as? String ?? "", a["name"] as? String ?? "fichier")

        case "convertToJpeg":
            return convertToJpeg(a["localPath"] as? String ?? "")

        case "pdfPageCount":
            guard let doc = PDFDocument(url: URL(fileURLWithPath: a["localPath"] as? String ?? "")) else {
                throw SmbFailure("UNSUPPORTED", "PDF illisible")
            }
            return doc.pageCount

        case "pdfRenderPage":
            guard let doc = PDFDocument(url: URL(fileURLWithPath: a["localPath"] as? String ?? "")),
                  let page = doc.page(at: (a["page"] as? NSNumber)?.intValue ?? 0) else {
                throw SmbFailure("UNSUPPORTED", "PDF illisible")
            }
            let width = CGFloat((a["width"] as? NSNumber)?.doubleValue ?? 1200)
            let box = page.bounds(for: .mediaBox)
            let scale = width / max(box.width, 1)
            let size = CGSize(width: width, height: box.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                UIColor.white.set()
                ctx.fill(CGRect(origin: .zero, size: size))
                ctx.cgContext.translateBy(x: 0, y: size.height)
                ctx.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: ctx.cgContext)
            }
            guard let png = img.pngData() else { throw SmbFailure("UNKNOWN") }
            return FlutterStandardTypedData(bytes: png)

        default:
            throw NotImplemented()
        }
    }

    /// Documents/Téléchargements : visible dans l'app Fichiers
    /// (UIFileSharingEnabled + LSSupportsOpeningDocumentsInPlace dans Info.plist).
    private func saveToDownloads(_ localPath: String, _ name: String) throws -> String {
        let fm = FileManager.default
        let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = docs.appendingPathComponent("Téléchargements", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        var dest = dir.appendingPathComponent(name)
        var n = 1
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        while fm.fileExists(atPath: dest.path) {
            let candidate = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            dest = dir.appendingPathComponent(candidate)
            n += 1
        }
        try fm.copyItem(at: URL(fileURLWithPath: localPath), to: dest)
        return "Fichiers › Sur mon iPhone › Mes NAS › Téléchargements › \(dest.lastPathComponent)"
    }

    private func convertToJpeg(_ localPath: String) -> String? {
        guard var img = UIImage(contentsOfFile: localPath) else { return nil }
        let maxSide = max(img.size.width, img.size.height)
        if maxSide > 4096 {
            let s = 4096 / maxSide
            let size = CGSize(width: img.size.width * s, height: img.size.height * s)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            img = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                img.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        guard let data = img.jpegData(compressionQuality: 0.9) else { return nil }
        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("conv_\(UUID().uuidString).jpg")
        do {
            try data.write(to: out)
            return out.path
        } catch {
            return nil
        }
    }
}
