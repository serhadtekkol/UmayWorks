import AppKit
import Foundation

/// Drives the "Güncelle" button next to Settings; `available` is the newer remote version.
@MainActor
final class UpdateStatus: ObservableObject {
    static let shared = UpdateStatus()
    @Published var available: String?
    @Published var isChecking = false
    @Published var lastResult: String?
    @Published var lastChecked: Date?

    func record(remote: String?) {
        lastChecked = Date()
        lastResult = remote.map { Updater.isNewer($0, than: Updater.currentVersion) ? "\($0) yayında" : "Güncel" }
            ?? "Kontrol edilemedi"
    }
}

/// Checks the `VERSION` file on GitHub at launch and, if newer, offers to replace this app
/// with the latest release zip (the same artifact `install.sh` uses).
enum Updater {
    static let versionURL = URL(string: "https://raw.githubusercontent.com/serhadtekkol/UmayWorks/main/VERSION")!
    static let zipURL = URL(string: "https://github.com/serhadtekkol/UmayWorks/releases/latest/download/UmayWorks.zip")!

    @MainActor static var isUpdating = false

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// "1.10.0" > "1.9.2"; missing parts count as 0.
    static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                .split(separator: ".").map { Int($0) ?? 0 }
        }
        let r = parts(remote), l = parts(local)
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0, b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    /// Latest version on GitHub, or nil when it cannot be read.
    static func fetchRemoteVersion() async -> String? {
        var request = URLRequest(url: versionURL, timeoutInterval: 10)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let remote = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !remote.isEmpty, remote.count < 32 else { return nil }
        return remote
    }

    /// Settings button: always answers, either the update question or "you are up to date".
    @MainActor
    static func checkManually() {
        guard !UpdateStatus.shared.isChecking else { return }
        UpdateStatus.shared.isChecking = true
        Task {
            let remote = await fetchRemoteVersion()
            UpdateStatus.shared.isChecking = false
            UpdateStatus.shared.record(remote: remote)
            guard let remote else {
                fail("GitHub'a ulaşılamadı. İnternet bağlantınızı kontrol edip tekrar deneyin.")
                return
            }
            if isNewer(remote, than: currentVersion) {
                UpdateStatus.shared.available = remote
                promptForUpdate(remote: remote)
            } else {
                let alert = NSAlert()
                alert.messageText = "UmayWorks güncel"
                alert.informativeText = "En son sürümü (\(currentVersion)) kullanıyorsunuz."
                present(alert)
            }
        }
    }

    @MainActor
    static func checkAtLaunch() {
        // Only for the packaged app; `swift run` / self-test have no bundle version.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task {
            let fetched = await fetchRemoteVersion()
            UpdateStatus.shared.record(remote: fetched)
            guard let remote = fetched, isNewer(remote, than: currentVersion) else { return }
            UpdateStatus.shared.available = remote
            // `--update-now`: skip the question (lets the whole flow be tested without a click).
            if CommandLine.arguments.contains("--update-now") {
                await install(expected: remote)
            } else {
                promptForUpdate(remote: remote)
            }
        }
    }

    /// Toolbar button: start right away, no question.
    @MainActor
    static func installAvailable() {
        guard let remote = UpdateStatus.shared.available, !isUpdating else { return }
        Task { await install(expected: remote) }
    }

    @MainActor
    private static func promptForUpdate(remote: String) {
        let alert = NSAlert()
        alert.messageText = "UmayWorks \(remote) yayında"
        alert.informativeText = "Şu an \(currentVersion) sürümünü kullanıyorsunuz. Güncellerseniz açık Claude/Antigravity oturumları /exit ile kapanır ve uygulama yeniden başlar."
        alert.addButton(withTitle: "Güncelle")
        alert.addButton(withTitle: "Daha sonra")
        present(alert) { response in
            guard response == .alertFirstButtonReturn else { return }
            Task { await install(expected: remote) }
        }
    }

    /// Shows the alert as a sheet on the app's own window, so it never appears on another screen.
    @MainActor
    private static func present(_ alert: NSAlert, then handler: @escaping (NSApplication.ModalResponse) -> Void = { _ in }) {
        NSApp.activate(ignoringOtherApps: true)
        let window = NSApp.mainWindow ?? NSApp.keyWindow
            ?? NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.fullSizeContentView) }
        if let window, window.attachedSheet == nil {
            window.makeKeyAndOrderFront(nil)
            alert.beginSheetModal(for: window, completionHandler: handler)
        } else {
            handler(alert.runModal())
        }
    }

    @MainActor
    private static func install(expected: String) async {
        let appURL = Bundle.main.bundleURL
        let parent = appURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path),
              FileManager.default.isWritableFile(atPath: appURL.path) else {
            fail("\(parent.path) klasörüne yazma izni yok. Terminal'de şunu çalıştırın:\ncurl -fsSL https://raw.githubusercontent.com/serhadtekkol/UmayWorks/main/install.sh | bash")
            return
        }

        // The app "closes" visually; only the progress window stays. Windows are hidden, not closed,
        // so a failure can bring everything back.
        isUpdating = true
        let hidden = NSApp.windows.filter { $0.isVisible }
        let progress = UpdateProgressWindow(screen: hidden.first?.screen ?? NSScreen.main)
        hidden.forEach { $0.orderOut(nil) }
        progress.show(status: "İndiriliyor…", fraction: nil)
        // Claude/Antigravity sessions get `/exit` while the download runs, so they save their context.
        let exiting = Task { await AppDelegate.sharedTabStore?.exitAllSessions() }

        func abort(_ message: String) {
            isUpdating = false
            progress.close()
            hidden.forEach { $0.makeKeyAndOrderFront(nil) }
            fail(message)
        }

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("umayworks-update-\(UUID().uuidString)")
        let zip = work.appendingPathComponent("UmayWorks.zip")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            try await download(zipURL, to: zip) { fraction in
                progress.show(status: "İndiriliyor… %\(Int(fraction * 100))", fraction: fraction)
            }
        } catch {
            abort("İndirme başarısız: \(error.localizedDescription)")
            return
        }

        progress.show(status: "Kuruluyor…", fraction: nil)
        let newApp = work.appendingPathComponent("UmayWorks.app")
        let staged = URL(fileURLWithPath: appURL.path + ".new")
        let current = currentVersion
        let problem: String? = await Task.detached {
            guard run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) else { return "İndirilen arşiv açılamadı." }
            let newVersion = Bundle(url: newApp)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
            guard isNewer(newVersion, than: current) else {
                return "Sürüm \(expected) henüz indirilemiyor (paket: \(newVersion.isEmpty ? "?" : newVersion)). Biraz sonra tekrar deneyin."
            }
            guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path]) else {
                return "İndirilen paketin imzası doğrulanamadı; güncelleme iptal edildi."
            }
            try? FileManager.default.removeItem(at: staged)
            guard run("/usr/bin/ditto", [newApp.path, staged.path]) else { return "Yeni sürüm \(parent.path) içine kopyalanamadı." }
            return nil
        }.value
        if let problem {
            try? FileManager.default.removeItem(at: staged)
            try? FileManager.default.removeItem(at: work)
            abort(problem)
            return
        }

        // After we exit: swap the staged bundle in (instant rename) and relaunch.
        // Paths go in as arguments, never into the script text.
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        rm -rf "$2" && mv "$3" "$2"
        open "$2"
        rm -rf "$4"
        """
        progress.show(status: "Oturumlar kapatılıyor…", fraction: 1)
        await exiting.value
        let swapper = Process()
        swapper.executableURL = URL(fileURLWithPath: "/bin/sh")
        swapper.arguments = ["-c", script, "umayworks-update",
                             String(ProcessInfo.processInfo.processIdentifier),
                             appURL.path, staged.path, work.path]
        do { try swapper.run() } catch {
            abort("Güncelleyici başlatılamadı: \(error.localizedDescription)")
            return
        }
        progress.show(status: "Yeniden başlatılıyor…", fraction: 1)
        try? await Task.sleep(for: .milliseconds(400))
        NSApp.terminate(nil)
    }

    /// Downloads with a native download task so the progress window can show a percentage.
    @MainActor
    private static func download(_ url: URL, to file: URL, progress: @escaping (Double) -> Void) async throws {
        let delegate = DownloadDelegate(destination: file, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: .main)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delegate.continuation = continuation
            session.downloadTask(with: url).resume()
        }
    }

    nonisolated private static func run(_ path: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    @MainActor
    private static func fail(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Güncelleme yapılamadı"
        alert.informativeText = message
        present(alert)
    }
}

/// Small centered window shown while the app downloads and installs an update.
@MainActor
private final class UpdateProgressWindow {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()

    init(screen: NSScreen?) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 110),
                        styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "UmayWorks güncelleniyor"
        panel.level = .floating
        panel.isReleasedWhenClosed = false

        label.font = .systemFont(ofSize: 13, weight: .medium)
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        let stack = NSStackView(views: [label, bar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        bar.widthAnchor.constraint(equalToConstant: 300).isActive = true
        panel.contentView = stack

        if let frame = (screen ?? NSScreen.main)?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.midY - panel.frame.height / 2))
        }
    }

    func show(status: String, fraction: Double?) {
        label.stringValue = status
        if let fraction {
            bar.isIndeterminate = false
            bar.stopAnimation(nil)
            bar.doubleValue = fraction
        } else {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func close() { panel.orderOut(nil) }
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate {
    let destination: URL
    let progress: (Double) -> Void
    var continuation: CheckedContinuation<Void, Error>?
    private var movedOK = false

    init(destination: URL, progress: @escaping (Double) -> Void) {
        self.destination = destination
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64) {
        if expected > 0 { progress(Double(written) / Double(expected)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The temp file is deleted when this returns, so move it now.
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { return }
        movedOK = (try? FileManager.default.moveItem(at: location, to: destination)) != nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
        } else if movedOK {
            progress(1)
            continuation?.resume()
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
        }
        continuation = nil
    }
}
