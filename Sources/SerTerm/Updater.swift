import AppKit
import Foundation

/// Checks the `VERSION` file on GitHub at launch and, if newer, offers to replace this app
/// with the latest release zip (the same artifact `install.sh` uses).
enum Updater {
    static let versionURL = URL(string: "https://raw.githubusercontent.com/serhadtekkol/UmayWorks/main/VERSION")!
    static let zipURL = URL(string: "https://github.com/serhadtekkol/UmayWorks/releases/latest/download/UmayWorks.zip")!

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

    @MainActor
    static func checkAtLaunch() {
        // Only for the packaged app; `swift run` / self-test have no bundle version.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        Task {
            var request = URLRequest(url: versionURL, timeoutInterval: 10)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let remote = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !remote.isEmpty, remote.count < 32,
                  isNewer(remote, than: currentVersion) else { return }
            promptForUpdate(remote: remote)
        }
    }

    @MainActor
    private static func promptForUpdate(remote: String) {
        let alert = NSAlert()
        alert.messageText = "UmayWorks \(remote) yayında"
        alert.informativeText = "Şu an \(currentVersion) sürümünü kullanıyorsunuz. Güncellerseniz uygulama yeniden başlar ve açık terminal sekmeleri kapanır."
        alert.addButton(withTitle: "Güncelle")
        alert.addButton(withTitle: "Daha sonra")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        Task { await install(expected: remote) }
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

        let work = FileManager.default.temporaryDirectory.appendingPathComponent("umayworks-update-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let (downloaded, response) = try await URLSession.shared.download(from: zipURL)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let zip = work.appendingPathComponent("UmayWorks.zip")
            try FileManager.default.moveItem(at: downloaded, to: zip)
            guard run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path]) else { throw CocoaError(.fileReadCorruptFile) }
        } catch {
            fail("İndirme başarısız: \(error.localizedDescription)")
            return
        }

        let newApp = work.appendingPathComponent("UmayWorks.app")
        let newVersion = Bundle(url: newApp)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        guard isNewer(newVersion, than: currentVersion) else {
            fail("Sürüm \(expected) henüz indirilemiyor (paket: \(newVersion.isEmpty ? "?" : newVersion)). Biraz sonra tekrar deneyin.")
            return
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path]) else {
            fail("İndirilen paketin imzası doğrulanamadı; güncelleme iptal edildi.")
            return
        }

        // Swap the bundle after we exit, then relaunch. Paths go in as arguments, never into the script text.
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        ditto "$3" "$2.new" && rm -rf "$2" && mv "$2.new" "$2"
        open "$2"
        rm -rf "$4"
        """
        let swapper = Process()
        swapper.executableURL = URL(fileURLWithPath: "/bin/sh")
        swapper.arguments = ["-c", script, "umayworks-update",
                             String(ProcessInfo.processInfo.processIdentifier),
                             appURL.path, newApp.path, work.path]
        do { try swapper.run() } catch {
            fail("Güncelleyici başlatılamadı: \(error.localizedDescription)")
            return
        }
        NSApp.terminate(nil)
    }

    private static func run(_ path: String, _ args: [String]) -> Bool {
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
        alert.runModal()
    }
}
