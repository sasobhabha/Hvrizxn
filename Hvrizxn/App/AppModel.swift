import Foundation
import SwiftUI

struct RepoSource: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let url: String
    let subtitle: String
}

enum AppPhase {
    case exploit
    case packages
}

@MainActor
final class AppModel: ObservableObject {
    @Published var phase: AppPhase = .exploit
    @Published var isExploiting = false
    @Published var showCongratulations = false
    @Published var logLines: [String] = []
    @Published var packages: [TCDebPackage] = []
    @Published var installed: [TCDebPackage] = []
    @Published var repos: [RepoSource] = AppModel.defaultRepos
    @Published var selectedPackage: TCDebPackage?
    @Published var pendingDebURL: URL?
    @Published var statusText = "Ready"
    @Published var lastError: String?
    @Published var respringError: String?
    @Published var watcherLog = ""
    @Published var isLoadingRepos = false
    @Published var isInstalling = false

    static let defaultRepos: [RepoSource] = [
        RepoSource(name: "Havoc", url: "https://havoc.app/",
                   subtitle: "Rootless tweaks and themes"),
        RepoSource(name: "Chariz", url: "https://repo.chariz.com/",
                   subtitle: "Popular rootless repository"),
        RepoSource(name: "BigBoss", url: "https://apt.thebigboss.org/repofiles/cydia/",
                   subtitle: "Classic Cydia repository"),
        RepoSource(name: "Bingner", url: "https://apt.bingner.com/",
                   subtitle: "Procursus / rootless packages"),
    ]

    init() {
        _ = try? TCVirtualFS.shared().prepareDirectories()
        refreshInstalled()
        if let args = ProcessInfo.processInfo.environment["TWEAKCORE_SHARED_DEB"],
           !args.isEmpty {
            pendingDebURL = URL(fileURLWithPath: args)
        }
    }

    var isExploited: Bool {
        TCKernel.shared().isReady
    }

    func appendLog(_ line: String) {
        let clean = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        logLines.append(clean)
        if logLines.count > 500 {
            logLines.removeFirst(logLines.count - 500)
        }
    }

    func runExploit() {
        guard !isExploiting else { return }
        isExploiting = true
        lastError = nil
        statusText = "Running Terminus exploit…"
        appendLog("Starting TweakCore watcher…")
        DispatchQueue.global(qos: .userInitiated).async {
            let watcher = TCWatcher.shared()
            var watcherError: NSError?
            let started = watcher.tcEnsureRunning()
            if !started {
                DispatchQueue.main.async {
                    self.isExploiting = false
                    self.lastError = watcherError?.localizedDescription
                        ?? "Watcher failed to start"
                    self.statusText = "Exploit failed"
                    self.appendLog("Watcher error: \(self.lastError ?? "unknown")")
                }
                return
            }
            DispatchQueue.main.async {
                self.appendLog("Watcher ready; starting Terminus KRW…")
            }
            var exploitError: NSError?
            let response = watcher.tcSend("EXPLOIT")
            DispatchQueue.main.async {
                if let response = response, response.hasPrefix("OK") {
                    self.isExploiting = false
                    self.statusText = "Kernel access ready"
                    self.appendLog("[TweakCore] \(response)")
                    self.appendLog("TweakCore hooks and path shim installed into SpringBoard.")
                    self.showCongratulations = true
                    self.refreshAll()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            self.phase = .packages
                            self.showCongratulations = false
                        }
                        self.refreshRepositories()
                        if let pending = self.pendingDebURL {
                            self.pendingDebURL = nil
                            self.openDeb(pending)
                        }
                    }
                } else {
                    self.isExploiting = false
                    let message = response ?? exploitError?.localizedDescription
                        ?? "Exploit failed"
                    self.lastError = message.replacingOccurrences(of: "ERR ", with: "")
                    self.statusText = "Exploit failed"
                    self.appendLog(message)
                }
            }
        }
    }

    func refreshInstalled() {
        installed = TCDeb.shared().installedPackages()
    }

    func refreshAll() {
        refreshInstalled()
    }

    func refreshRepositories() {
        guard !isLoadingRepos else { return }
        isLoadingRepos = true
        let repoSnapshot = repos
        DispatchQueue.global(qos: .userInitiated).async {
            var fetched: [TCDebPackage] = []
            let semaphore = DispatchSemaphore(value: 0)
            let group = DispatchGroup()
            let lock = NSLock()
            for repo in repoSnapshot {
                group.enter()
                AppModel.fetchPackages(for: repo) { list in
                    lock.lock()
                    fetched.append(contentsOf: list)
                    lock.unlock()
                    group.leave()
                }
            }
            group.notify(queue: .global()) {
                semaphore.signal()
            }
            _ = semaphore.wait(timeout: .now() + 30)
            lock.lock()
            let all = fetched
            lock.unlock()
            let sorted = all.sorted {
                ($0.name.lowercased(), $0.packageID) <
                ($1.name.lowercased(), $1.packageID)
            }
            DispatchQueue.main.async {
                if !sorted.isEmpty { self.packages = sorted }
                self.isLoadingRepos = false
            }
        }
    }

    nonisolated static func fetchPackages(for repo: RepoSource,
                                          completion: @escaping ([TCDebPackage]) -> Void) {
        guard let base = URL(string: repo.url) else {
            completion([]); return
        }
        let candidates = [base.appendingPathComponent("Packages.gz"),
                          base.appendingPathComponent("Packages")]
        func attempt(_ index: Int) {
            guard index < candidates.count else {
                completion([]); return
            }
            var request = URLRequest(url: candidates[index])
            request.timeoutInterval = 12
            request.setValue("TweakCore/1.0", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: request) { data, response, _ in
                guard let data = data, !data.isEmpty,
                      let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    attempt(index + 1)
                    return
                }
                var plain: Data? = data
                if data.count >= 2, data[0] == 0x1f, data[1] == 0x8b {
                    var error: NSError?
                    plain = TCGunzipData(data, &error)
                }
                guard let plain = plain else {
                    attempt(index + 1)
                    return
                }
                let parsed = TCParsePackagesIndex(plain, repo.url, repo.name)
                completion(parsed)
            }.resume()
        }
        attempt(0)
    }

    func copyToInbox(_ source: URL) -> URL? {
        let fm = FileManager.default
        let inbox = TCVirtualFS.shared().inboxPath
        try? fm.createDirectory(atPath: inbox, withIntermediateDirectories: true)
        let dest = URL(fileURLWithPath: inbox)
            .appendingPathComponent(source.lastPathComponent)
        try? fm.removeItem(at: dest)
        do {
            try fm.copyItem(at: source, to: dest)
            return dest
        } catch {
            lastError = error.localizedDescription
            return nil
        }
    }

    func openDeb(_ url: URL) {
        guard let local = copyToInbox(url) else { return }
        var error: NSError?
        guard let pkg = TCDeb.shared().tcInspect(local.path) else {
            lastError = error?.localizedDescription ?? "Could not read .deb"
            return
        }
        pkg.localPath = local.path
        selectedPackage = pkg
        phase = .packages
    }

    func handleIncomingURL(_ url: URL) {
        if url.scheme == "file" || url.pathExtension.lowercased() == "deb" {
            if isExploited {
                openDeb(url)
            } else {
                pendingDebURL = url
                statusText = "Install the shared .deb after running Exploit"
            }
        }
    }

    func install(_ pkg: TCDebPackage) {
        guard !isInstalling else { return }
        if pkg.paid {
            lastError = "This is a paid package. Buy it in Sileo or Zebra, then share the .deb file to Hvrizxn."
            return
        }
        isInstalling = true
        lastError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            var localPath = pkg.localPath
            var downloadMessage: String?
            if localPath == nil {
                guard let base = URL(string: pkg.repoURL),
                      let remote = URL(string: pkg.filename, relativeTo: base)?.absoluteURL else {
                    DispatchQueue.main.async {
                        self.isInstalling = false
                        self.lastError = "Package has no download URL"
                    }
                    return
                }
                let semaphore = DispatchSemaphore(value: 0)
                var downloaded: URL?
                var request = URLRequest(url: remote)
                request.timeoutInterval = 120
                request.setValue("TweakCore/1.0", forHTTPHeaderField: "User-Agent")
                URLSession.shared.downloadTask(with: request) { url, response, error in
                    defer { semaphore.signal() }
                    if let http = response as? HTTPURLResponse,
                       !(200..<300).contains(http.statusCode) {
                        if let url = url,
                           let data = try? Data(contentsOf: url), data.count < 2048,
                           let text = String(data: data, encoding: .utf8)?
                               .trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty {
                            downloadMessage = text
                        } else {
                            downloadMessage = "Download failed (HTTP \(http.statusCode))"
                        }
                        return
                    }
                    if let error = error {
                        downloadMessage = error.localizedDescription
                        return
                    }
                    guard let url = url else {
                        downloadMessage = "Download failed"
                        return
                    }
                    var head = Data()
                    if let handle = try? FileHandle(forReadingFrom: url) {
                        head = (try? handle.read(upToCount: 8)) ?? Data()
                        try? handle.close()
                    }
                    guard head == Data("!<arch>\n".utf8) else {
                        if let data = try? Data(contentsOf: url), data.count < 2048,
                           let text = String(data: data, encoding: .utf8)?
                               .trimmingCharacters(in: .whitespacesAndNewlines),
                           !text.isEmpty {
                            downloadMessage = text
                        } else {
                            downloadMessage = "Server did not return a .deb file"
                        }
                        return
                    }
                    let debs = URL(fileURLWithPath: TCVirtualFS.shared().rootPath)
                        .appendingPathComponent("Debs")
                    try? FileManager.default.createDirectory(at: debs,
                        withIntermediateDirectories: true)
                    let dest = debs.appendingPathComponent(
                        (pkg.packageID + "_" + pkg.version + ".deb")
                            .replacingOccurrences(of: "/", with: "_"))
                    try? FileManager.default.removeItem(at: dest)
                    if (try? FileManager.default.copyItem(at: url, to: dest)) != nil {
                        downloaded = dest
                    }
                }.resume()
                _ = semaphore.wait(timeout: .now() + 120)
                localPath = downloaded?.path
            }
            if let message = downloadMessage {
                DispatchQueue.main.async {
                    self.isInstalling = false
                    self.lastError = message
                }
                return
            }
            guard let path = localPath else {
                DispatchQueue.main.async {
                    self.isInstalling = false
                    self.lastError = "Download failed"
                }
                return
            }
            var installError: NSError?
            let watcher = TCWatcher.shared()
            var response: String? = nil
            var watcherError: NSError?
            if watcher.tcEnsureRunning() {
                response = watcher.tcSend("INSTALL \(path)")
            }
            var ok = response?.hasPrefix("OK") == true
            if !ok {
                ok = TCDeb.shared().tcInstall(path)
            }
            if !ok {
                let simple = TCDeb.shared().lastSimpleError
                let watcherError = response?.replacingOccurrences(of: "ERR ", with: "")
                DispatchQueue.main.async {
                    self.isInstalling = false
                    self.lastError = installError?.localizedDescription
                        ?? (simple.isEmpty ? nil : simple)
                        ?? watcherError
                        ?? "Install failed"
                }
                return
            }
            DispatchQueue.main.async {
                self.isInstalling = false
                self.refreshInstalled()
                self.appendLog("Installed \(pkg.name) \(pkg.version)")
                self.selectedPackage = nil
            }
        }
    }

    func uninstall(_ pkg: TCDebPackage) {
        var error: NSError?
        if TCDeb.shared().tcUninstall(pkg.packageID) {
            refreshInstalled()
            appendLog("Uninstalled \(pkg.name)")
        } else {
            lastError = error?.localizedDescription
        }
    }

    func refreshWatcherLog() {
        DispatchQueue.global(qos: .utility).async {
            let watcherText = TCWatcher.shared().tailLogs(200)
            let springboardPath = URL(fileURLWithPath:
                TCVirtualFS.shared().rootPath)
                .appendingPathComponent("Logs/springboard.log").path
            let springboardText: String
            if let text = try? NSString(contentsOfFile: springboardPath,
                                        encoding: String.Encoding.utf8.rawValue) {
                springboardText = text as String
            } else {
                springboardText = ""
            }
            var combined = ""
            if !springboardText.isEmpty {
                combined = "== SpringBoard ==\n\(springboardText)\n"
            }
            combined += "== Watcher ==\n\(watcherText)"
            DispatchQueue.main.async {
                self.watcherLog = combined
            }
        }
    }

    func respring() {
        respringError = nil
        DispatchQueue.global(qos: .userInitiated).async {
            let watcher = TCWatcher.shared()
            var response: String? = nil
            if watcher.tcEnsureRunning() {
                response = watcher.tcSend("RESPRING")
            }
            if response?.hasPrefix("OK") == true {
                DispatchQueue.main.async {
                    self.appendLog("Respring requested (KRW watcher stays alive)")
                }
            } else {
                var message = response?.replacingOccurrences(of: "ERR ", with: "") ?? ""
                if message.isEmpty { message = "TweakCore watcher is not running" }
                DispatchQueue.main.async {
                    self.respringError = message
                    self.appendLog("Respring failed: \(message)")
                }
            }
        }
    }
}
