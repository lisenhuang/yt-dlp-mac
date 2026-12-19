import Darwin
import Foundation
import SwiftUI
import UserNotifications

struct ParsedLine: Sendable {
    var progress: Double?
    var speed: String?
    var eta: String?
    var fileSize: String?
    var filePath: String?
    var isMerging = false
    var stage: String?

    nonisolated init(
        progress: Double? = nil, speed: String? = nil, eta: String? = nil,
        fileSize: String? = nil, filePath: String? = nil,
        isMerging: Bool = false, stage: String? = nil
    ) {
        self.progress = progress; self.speed = speed; self.eta = eta
        self.fileSize = fileSize; self.filePath = filePath
        self.isMerging = isMerging; self.stage = stage
    }
}

nonisolated struct VideoMetadata: Sendable {
    var title: String
    var duration: String
    var fileSize: String
}

struct BrowserCookieExportResult: Sendable {
    var cookieText: String?
    var errorMessage: String?
}

nonisolated struct DownloadPreparationError: LocalizedError, Sendable {
    let message: String
    let recovery: DownloadRecovery

    var errorDescription: String? { message }
}

enum CookieSource: String, CaseIterable, Identifiable {
    case none = "None"
    case browser = "From Browser"
    case file = "From File"

    var id: String { rawValue }
}

enum BrowserChoice: String, CaseIterable, Identifiable {
    case chrome = "chrome"
    case firefox = "firefox"
    case safari = "safari"
    case edge = "edge"
    case brave = "brave"
    case opera = "opera"
    case chromium = "chromium"

    var id: String { rawValue }

    nonisolated var displayName: String {
        switch self {
        case .chrome: "Chrome"
        case .firefox: "Firefox"
        case .safari: "Safari"
        case .edge: "Edge"
        case .brave: "Brave"
        case .opera: "Opera"
        case .chromium: "Chromium"
        }
    }

    var icon: String {
        switch self {
        case .chrome: "globe"
        case .firefox: "flame"
        case .safari: "safari"
        case .edge: "globe"
        case .brave: "shield"
        case .opera: "globe"
        case .chromium: "globe"
        }
    }
}

/// Whether this app process can read the OS-protected browser cookie store.
/// `.denied` almost always means the app is missing Full Disk Access.
enum FullDiskAccessStatus: Equatable {
    case granted
    case denied
    case unknown
}

@Observable
final class DownloadManager {
    var downloads: [DownloadItem] = []
    var downloadPath: String
    var ytdlpPath: String
    var cookiesPath: String
    var cookieSource: CookieSource
    var cookiesBrowser: BrowserChoice
    var maxConcurrentDownloads: Int
    var selectedQuality: VideoQuality
    var ytdlpFound: Bool = false
    var ytdlpSetupStatus: YTDLPSetupStatus = .unknown
    var ytdlpVersion: String = ""
    /// A silent on-launch yt-dlp update is in flight. Unlike `.downloading`, this
    /// does NOT block downloads — the existing working binary stays usable.
    var isAutoUpdatingYTDLP = false
    var diagnosticsLog: String
    var lastBrowserCookieReadAt: Date?
    var browserCookiesPreview: String = ""
    var browserCookiesPreviewError: String = ""
    var isFetchingBrowserCookiesPreview = false
    var browserCookiesCachedAt: Date?

    /// Guards the once-per-launch setup checks (`onAppear` can fire more
    /// than once for the same window).
    @ObservationIgnored var didCheckForUpdateOnLaunch = false
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let notifications: UNUserNotificationCenter?
    private(set) var runtimeStatus = "Checking…"
    @ObservationIgnored private var jsRuntime: JSRuntime?
    @ObservationIgnored private var isPreparingJSRuntime = false

    enum YTDLPSetupStatus: Equatable {
        case unknown
        case downloading
        case ready
        case failed(String)
    }

    nonisolated static let ytdlpDownloadURL = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos"
    nonisolated static let diagnosticsLogDefaultsKey = "diagnosticsLog"
    nonisolated static let lastBrowserCookieReadAtDefaultsKey = "lastBrowserCookieReadAt"
    nonisolated static let browserCookiesPreviewDefaultsKey = "browserCookiesPreview"
    nonisolated static let browserCookiesCachedAtDefaultsKey = "browserCookiesCachedAt"
    private static let literalPathsDefaultsKey = "storesLiteralFilePaths"

    nonisolated static var bundledYTDLPDirectory: String {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return appSupport.appendingPathComponent("yt-dlp-mac").path
    }

    nonisolated static var bundledYTDLPPath: String {
        bundledYTDLPDirectory + "/yt-dlp"
    }

    // Older versions installed into a literal "Application%20Support" folder.
    private nonisolated static var legacyYTDLPPath: String {
        URL(fileURLWithPath: bundledYTDLPPath).path()
    }

    nonisolated static var browserCookiesCachePath: String {
        bundledYTDLPDirectory + "/browser-cookies.txt"
    }

    init(defaults: UserDefaults = .standard, notifications: UNUserNotificationCenter? = .current()) {
        self.notifications = notifications
        self.defaults = defaults
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let savedDownloadPath = defaults.string(forKey: "downloadPath") ?? "\(home)/Downloads"
        let savedCookiesPath = defaults.string(forKey: "cookiesPath") ?? ""
        let usesLiteralPaths = defaults.bool(forKey: Self.literalPathsDefaultsKey)
        self.downloadPath = usesLiteralPaths ? savedDownloadPath : Self.restoreLegacyPath(savedDownloadPath)
        let savedExecutable = defaults.string(forKey: "ytdlpPath") ?? ""
        self.ytdlpPath = usesLiteralPaths ? savedExecutable : Self.restoreLegacyPath(savedExecutable)
        self.cookiesPath = usesLiteralPaths ? savedCookiesPath : Self.restoreLegacyPath(savedCookiesPath)
        self.cookieSource = Self.savedCookieSource(defaults.string(forKey: "cookieSource"), filePath: savedCookiesPath)
        self.cookiesBrowser = BrowserChoice(rawValue: defaults.string(forKey: "cookiesBrowser") ?? "") ?? .chrome
        self.maxConcurrentDownloads = max(1, defaults.integer(forKey: "maxConcurrent") == 0 ? 3 : defaults.integer(forKey: "maxConcurrent"))
        self.selectedQuality = VideoQuality(rawValue: defaults.string(forKey: "quality") ?? "") ?? .best
        self.diagnosticsLog = defaults.string(forKey: Self.diagnosticsLogDefaultsKey) ?? ""
        self.browserCookiesPreview = defaults.string(forKey: Self.browserCookiesPreviewDefaultsKey) ?? ""
        if let timestamp = defaults.object(forKey: Self.lastBrowserCookieReadAtDefaultsKey) as? TimeInterval {
            self.lastBrowserCookieReadAt = Date(timeIntervalSince1970: timestamp)
        } else {
            self.lastBrowserCookieReadAt = nil
        }
        if let timestamp = defaults.object(forKey: Self.browserCookiesCachedAtDefaultsKey) as? TimeInterval {
            self.browserCookiesCachedAt = Date(timeIntervalSince1970: timestamp)
        } else {
            self.browserCookiesCachedAt = nil
        }

        if ytdlpPath.isEmpty || ytdlpPath == Self.legacyYTDLPPath {
            ytdlpPath = Self.resolveYTDLPPath()
        }
        ytdlpFound = FileManager.default.isExecutableFile(atPath: ytdlpPath)
        ytdlpSetupStatus = ytdlpFound ? .ready : .unknown

        notifications?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func saveSettings() {
        defaults.set(true, forKey: Self.literalPathsDefaultsKey)
        defaults.set(downloadPath, forKey: "downloadPath")
        defaults.set(ytdlpPath, forKey: "ytdlpPath")
        defaults.set(cookiesPath, forKey: "cookiesPath")
        defaults.set(cookieSource.rawValue, forKey: "cookieSource")
        defaults.set(cookiesBrowser.rawValue, forKey: "cookiesBrowser")
        defaults.set(maxConcurrentDownloads, forKey: "maxConcurrent")
        defaults.set(selectedQuality.rawValue, forKey: "quality")
        defaults.set(diagnosticsLog, forKey: Self.diagnosticsLogDefaultsKey)
        defaults.set(lastBrowserCookieReadAt?.timeIntervalSince1970, forKey: Self.lastBrowserCookieReadAtDefaultsKey)
        defaults.set(browserCookiesPreview, forKey: Self.browserCookiesPreviewDefaultsKey)
        defaults.set(browserCookiesCachedAt?.timeIntervalSince1970, forKey: Self.browserCookiesCachedAtDefaultsKey)
        ytdlpFound = FileManager.default.isExecutableFile(atPath: ytdlpPath)
        ytdlpSetupStatus = ytdlpFound ? .ready : .unknown
    }

    /// Older folder and cookie pickers saved percent-encoded URL paths.
    nonisolated static func restoreLegacyPath(_ path: String) -> String {
        let fileManager = FileManager.default
        guard path.hasPrefix("/"),
              let decodedPath = path.removingPercentEncoding,
              decodedPath != path,
              !fileManager.fileExists(atPath: path),
              fileManager.fileExists(atPath: decodedPath)
        else {
            return path
        }
        return decodedPath
    }

    func copyDiagnosticsLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(diagnosticsLog, forType: .string)
    }

    func clearDiagnosticsLog() {
        diagnosticsLog = ""
        saveSettings()
    }

    func noteBrowserCookiesRead(at date: Date = Date()) {
        lastBrowserCookieReadAt = date
        saveSettings()
    }

    func copyBrowserCookiesPreview() {
        guard !browserCookiesPreview.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(browserCookiesPreview, forType: .string)
    }

    func invalidateBrowserCookiesCache() {
        browserCookiesPreview = ""
        browserCookiesPreviewError = ""
        browserCookiesCachedAt = nil
        lastBrowserCookieReadAt = nil
        try? FileManager.default.removeItem(atPath: Self.browserCookiesCachePath)
        saveSettings()
    }

    func fetchBrowserCookiesPreview() {
        if !browserCookiesPreview.isEmpty {
            browserCookiesPreviewError = ""
            return
        }

        guard ytdlpFound else {
            browserCookiesPreviewError = "yt-dlp is not available."
            return
        }
        guard cookieSource == .browser else {
            browserCookiesPreviewError = "Cookie Source must be set to From Browser."
            return
        }

        isFetchingBrowserCookiesPreview = true
        browserCookiesPreviewError = ""

        let ytdlpPath = self.ytdlpPath
        let browser = self.cookiesBrowser
        let urlHint = downloads.first?.url ?? "https://www.youtube.com/watch?v=dQw4w9WgXcQ"
        let cachePath = Self.browserCookiesCachePath

        Task.detached {
            if let cachedPreview = Self.readBrowserCookiesCacheSync(path: cachePath) {
                await MainActor.run {
                    self.browserCookiesPreview = cachedPreview.text
                    self.browserCookiesCachedAt = cachedPreview.cachedAt
                    self.browserCookiesPreviewError = ""
                    self.isFetchingBrowserCookiesPreview = false
                    self.saveSettings()
                }
                return
            }

            let result = Self.exportBrowserCookiesSync(
                ytdlpPath: ytdlpPath,
                browser: browser,
                outputPath: cachePath,
                urlHint: urlHint
            )

            await MainActor.run {
                if let cookieText = result.cookieText {
                    self.browserCookiesPreview = cookieText
                    self.browserCookiesCachedAt = Date()
                    self.browserCookiesPreviewError = ""
                    self.noteBrowserCookiesRead()
                } else {
                    self.browserCookiesPreview = ""
                    self.browserCookiesCachedAt = nil
                    self.browserCookiesPreviewError = result.errorMessage ?? "Failed to export browser cookies."
                }
                self.isFetchingBrowserCookiesPreview = false
                self.saveSettings()
            }
        }
    }

    func appendDiagnosticsEntry(
        title: String,
        url: String,
        message: String,
        rawError: String = "",
        cookieSource: CookieSource,
        cookieBrowser: BrowserChoice,
        cookieFile: String
    ) {
        let entry = Self.makeDiagnosticsEntry(
            title: title,
            url: url,
            message: message,
            rawError: rawError,
            cookieSource: cookieSource,
            cookieBrowser: cookieBrowser,
            cookieFile: cookieFile
        )
        diagnosticsLog = diagnosticsLog.isEmpty ? entry : "\(entry)\n\n\(diagnosticsLog)"
        saveSettings()
    }

    nonisolated static func savedCookieSource(_ source: String?, filePath: String) -> CookieSource {
        // Only settings predating the source picker infer the mode from the file.
        guard let source else { return filePath.isEmpty ? .none : .file }
        return CookieSource(rawValue: source) ?? .none
    }

    /// Builds cookie arguments based on user's chosen cookie source.
    nonisolated static func cookieArgs(source: CookieSource, browser: BrowserChoice, filePath: String) -> [String] {
        switch source {
        case .none:
            return []
        case .browser:
            return ["--cookies-from-browser", browser.rawValue]
        case .file:
            return ["--cookies", filePath]
        }
    }

    nonisolated static func prepareDownloadFolder(
        at path: String,
        requireWritable: Bool = true
    ) throws(DownloadPreparationError) -> URL {
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DownloadPreparationError(message: "Choose a folder for downloaded videos.", recovery: .downloadFolder)
        }

        let folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else {
                throw DownloadPreparationError(
                    message: "The download path points to a file: \(folder.path)",
                    recovery: .downloadFolder
                )
            }
        } else {
            do {
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            } catch {
                throw DownloadPreparationError(
                    message: "Couldn’t create the download folder at \(folder.path). \(error.localizedDescription)",
                    recovery: .downloadFolder
                )
            }
        }

        if requireWritable && !fileManager.isWritableFile(atPath: folder.path) {
            throw DownloadPreparationError(
                message: "The app can’t write to the download folder: \(folder.path)",
                recovery: .downloadFolder
            )
        }
        return folder
    }

    nonisolated static func prepareCookieFile(at path: String) throws(DownloadPreparationError) -> String {
        let recovery = DownloadRecovery.cookies(
            hint: "Select a fresh cookies.txt file or switch to From Browser, then retry."
        )
        guard !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DownloadPreparationError(message: "No cookies file is selected.", recovery: recovery)
        }

        let file = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let resolvedFile = file.resolvingSymlinksInPath()
        let values = try? resolvedFile.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values?.isRegularFile == true,
              let size = values?.fileSize, size > 0,
              FileManager.default.isReadableFile(atPath: file.path)
        else {
            throw DownloadPreparationError(
                message: "The cookies file is missing, empty, or unreadable: \(file.path)",
                recovery: recovery
            )
        }
        return file.path
    }

    nonisolated static func jsRuntimeArgs(_ runtime: JSRuntime?) -> [String] {
        guard let runtime else { return [] }
        return ["--js-runtimes", "\(runtime.name):\(runtime.path)"]
    }

    // MARK: - Full Disk Access

    /// Safari's cookie store lives in OS-protected locations that require Full Disk Access.
    nonisolated static var safariCookiePaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/Library/Cookies/Cookies.binarycookies",
            "\(home)/Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
        ]
    }

    /// Probes whether this app process can actually read Safari's cookie store.
    ///
    /// When yt-dlp is launched by this app, macOS evaluates Full Disk Access against the
    /// responsible process — this app — so a child yt-dlp benefits from the app's grant
    /// (the same reason `yt-dlp --cookies-from-browser safari` works from a Terminal that
    /// already has Full Disk Access). This probe therefore reflects what that command will
    /// be able to do. A `.denied` result means the app itself needs Full Disk Access;
    /// granting it to the yt-dlp binary alone has no effect, because the app is the
    /// responsible process macOS checks.
    nonisolated static func safariCookieAccess() -> FullDiskAccessStatus {
        var sawProtectedFile = false
        for path in safariCookiePaths {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            // EPERM / EACCES → the file is there but TCC blocked the read.
            // ENOENT → the file simply doesn't exist on this machine.
            if errno != ENOENT {
                sawProtectedFile = true
            }
        }
        return sawProtectedFile ? .denied : .unknown
    }

    /// Opens System Settings → Privacy & Security → Full Disk Access, falling back to the
    /// general Privacy & Security pane if the deep-linked anchor isn't accepted.
    func openFullDiskAccessSettings() {
        let fullDiskAccessPane = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        let privacyPane = "x-apple.systempreferences:com.apple.preference.security"
        if let url = URL(string: fullDiskAccessPane), NSWorkspace.shared.open(url) {
            return
        }
        if let fallback = URL(string: privacyPane) {
            NSWorkspace.shared.open(fallback)
        }
    }

    /// Recognizes the macOS Full Disk Access failure that blocks reading Safari's cookie
    /// store, e.g. `ERROR: [Errno 1] Operation not permitted: '…/Cookies.binarycookies'`.
    ///
    /// Deliberately scoped to Safari's protected cookie file: Chrome/Firefox keep cookies in
    /// `~/Library/Application Support`, which doesn't require Full Disk Access, so their
    /// permission or keychain errors must not be misreported as an FDA problem.
    nonisolated static func isCookiePermissionError(_ message: String) -> Bool {
        let lowered = message.lowercased()
        let isPermissionDenied = lowered.contains("operation not permitted")
            || lowered.contains("[errno 1]")    // EPERM
            || lowered.contains("[errno 13]")   // EACCES
            || lowered.contains("permission denied")
        let mentionsSafariCookieStore = lowered.contains("binarycookies")
            || lowered.contains("library/cookies")
            || (lowered.contains("safari") && lowered.contains("cookie"))
        return isPermissionDenied && mentionsSafariCookieStore
    }

    // MARK: - yt-dlp Discovery & Auto-Install

    /// Priority: bundled (Application Support) → Homebrew → system PATH
    nonisolated static func resolveYTDLPPath() -> String {
        if FileManager.default.isExecutableFile(atPath: bundledYTDLPPath) {
            return bundledYTDLPPath
        }
        if FileManager.default.isExecutableFile(atPath: legacyYTDLPPath) {
            return legacyYTDLPPath
        }
        return findSystemYTDLP()
    }

    nonisolated static func findSystemYTDLP() -> String {
        let candidates = [
            "/opt/homebrew/bin/yt-dlp",
            "/usr/local/bin/yt-dlp",
            "/usr/bin/yt-dlp",
        ]
        for path in candidates {
            if FileManager.default.isExecutableFile(atPath: path) {
                return path
            }
        }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["which", "yt-dlp"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.environment = shellEnvironment()
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let result = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !result.isEmpty && FileManager.default.isExecutableFile(atPath: result) {
                return result
            }
        } catch {}
        return bundledYTDLPPath
    }

    /// Downloads the latest yt-dlp binary from GitHub to Application Support.
    ///
    /// When `background` is true (the on-launch auto-update), the fetch is silent:
    /// it does NOT enter the `.downloading` state that hides the Download button,
    /// so the existing working binary stays usable, and a failure is swallowed
    /// rather than surfaced as an error. When false (first-time install or a
    /// user-tapped Install/Update), it shows the normal setup UI.
    func installOrUpdateYTDLP(background: Bool = false) {
        if background {
            isAutoUpdatingYTDLP = true
        } else {
            ytdlpSetupStatus = .downloading
        }

        Task.detached {
            do {
                let dir = Self.bundledYTDLPDirectory
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

                let url = URL(string: Self.ytdlpDownloadURL)!
                let (tempURL, response) = try await URLSession.shared.download(from: url)

                guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
                    await MainActor.run {
                        if background {
                            self.isAutoUpdatingYTDLP = false
                        } else {
                            self.ytdlpSetupStatus = .failed("Download failed (bad response)")
                        }
                    }
                    return
                }

                // Atomically swap the binary in so a download launched mid-update
                // never sees a missing or half-written executable.
                let destination = URL(fileURLWithPath: Self.bundledYTDLPPath)
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: tempURL)
                } else {
                    try FileManager.default.moveItem(at: tempURL, to: destination)
                }

                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o755],
                    ofItemAtPath: Self.bundledYTDLPPath
                )

                await MainActor.run {
                    self.ytdlpPath = Self.bundledYTDLPPath
                    self.ytdlpFound = true
                    if background {
                        self.isAutoUpdatingYTDLP = false
                    } else {
                        self.ytdlpSetupStatus = .ready
                    }
                    self.saveSettings()
                    self.fetchYTDLPVersion()
                }
            } catch {
                await MainActor.run {
                    if background {
                        self.isAutoUpdatingYTDLP = false
                    } else {
                        self.ytdlpSetupStatus = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    /// Publish initial setup synchronously so the first download can see it.
    private func setupJSRuntime() {
        isPreparingJSRuntime = true
        Task.detached {
            let installed = JSRuntime.resolve()
            if let (runtime, version) = installed {
                await MainActor.run {
                    self.jsRuntime = runtime
                    self.runtimeStatus = "\(runtime.name == "deno" ? "Deno" : "Node.js") \(version)"
                    self.isPreparingJSRuntime = false
                }
                guard runtime.path == JSRuntime.managedDeno.path else { return }
            } else {
                await MainActor.run { self.runtimeStatus = "Installing Deno…" }
            }

            // Keep the current runtime (or no flags) on failure. Retry next launch.
            let deno = try? await JSRuntime.installDeno(currentVersion: installed?.version)
            await MainActor.run {
                if let deno {
                    self.jsRuntime = deno.runtime
                    self.runtimeStatus = "Deno \(deno.version)"
                } else if self.jsRuntime == nil {
                    self.runtimeStatus = "Unavailable. Reopen the app to retry."
                }
                self.isPreparingJSRuntime = false
            }
        }
    }

    /// Called on launch: installs yt-dlp if missing, otherwise checks GitHub for a
    /// newer release and updates the app-managed binary automatically. Runs once
    /// per launch.
    ///
    /// Only the app's own bundled binary is auto-updated. A Homebrew/system or
    /// user-chosen custom binary is left untouched (we just read its version),
    /// because silently replacing a package-manager install would be wrong — and
    /// `yt-dlp -U` refuses on those anyway.
    func autoUpdateYTDLPIfNeeded() {
        if didCheckForUpdateOnLaunch { return }
        didCheckForUpdateOnLaunch = true
        setupJSRuntime()

        guard ytdlpFound else {
            installOrUpdateYTDLP()
            return
        }

        let path = ytdlpPath
        let isAppManaged = path == Self.bundledYTDLPPath || path == Self.legacyYTDLPPath

        Task.detached {
            let installed = Self.getVersionSync(executablePath: path)
            await MainActor.run { self.ytdlpVersion = installed }

            guard isAppManaged,
                  let latest = await Self.fetchLatestRelease(repository: "yt-dlp/yt-dlp")?.tag_name,
                  !latest.isEmpty, !installed.isEmpty, latest != installed
            else { return }

            await MainActor.run { self.installOrUpdateYTDLP(background: true) }
        }
    }

    nonisolated struct Release: Decodable, Sendable {
        nonisolated struct Asset: Decodable, Sendable {
            let name: String
            let digest: String?
        }
        let tag_name: String
        let assets: [Asset]
    }

    /// Fetches the latest stable release from GitHub.
    /// Returns `nil` on any network/parse error so callers can simply keep the
    /// currently installed binary.
    nonisolated static func fetchLatestRelease(repository: String) async -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("yt-dlp-mac", forHTTPHeaderField: "User-Agent")  // GitHub requires a UA
        request.timeoutInterval = 15

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200
        else {
            return nil
        }
        return try? JSONDecoder().decode(Release.self, from: data)
    }

    func fetchYTDLPVersion() {
        guard ytdlpFound else { return }
        let path = ytdlpPath
        Task.detached {
            let version = Self.getVersionSync(executablePath: path)
            await MainActor.run {
                self.ytdlpVersion = version
            }
        }
    }

    nonisolated static func getVersionSync(executablePath: String) -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = ["--version"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return "" }
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        } catch {
            return ""
        }
    }

    nonisolated static func shellEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        env["PATH"] = extraPaths + ":" + (env["PATH"] ?? "")
        return env
    }

    // MARK: - Download Management

    var activeCount: Int {
        downloads.filter { $0.status.isActive }.count
    }

    func addDownload(url: String) {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let urls = trimmed.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for u in urls {
            let item = DownloadItem(url: u, quality: selectedQuality)
            downloads.insert(item, at: 0)
        }
        startNextDownloads()
    }

    func cancelDownload(_ item: DownloadItem) {
        item.activityToken = UUID()
        item.status = .cancelled
        item.workerTask?.cancel()
        item.process?.terminate()
        item.process = nil
        item.workerTask = nil
        item.downloadStage = ""
        startNextDownloads()
    }

    func retryDownload(_ item: DownloadItem) {
        item.activityToken = UUID()
        item.workerTask?.cancel()
        item.process?.terminate()
        item.process = nil
        item.workerTask = nil
        item.status = .queued
        item.progress = 0
        item.speed = ""
        item.eta = ""
        item.duration = ""
        item.fileSize = ""
        item.downloadStage = ""
        startNextDownloads()
    }

    func removeDownload(_ item: DownloadItem) {
        item.activityToken = UUID()
        item.workerTask?.cancel()
        if item.status.isActive {
            item.process?.terminate()
            item.process = nil
        }
        item.workerTask = nil
        downloads.removeAll { $0.id == item.id }
        startNextDownloads()
    }

    func clearCompleted() {
        downloads.removeAll {
            if case .completed = $0.status { return true }
            return false
        }
    }

    func openFile(_ item: DownloadItem) {
        guard let path = item.filePath else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func revealInFinder(_ item: DownloadItem) {
        if let path = item.filePath {
            NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: downloadPath))
        }
    }

    func shareFile(_ item: DownloadItem) {
        guard let path = item.filePath else { return }
        let url = URL(fileURLWithPath: path)
        let picker = NSSharingServicePicker(items: [url])
        if let window = NSApp.keyWindow, let contentView = window.contentView {
            let frame = contentView.bounds
            let point = NSRect(x: frame.midX, y: frame.midY, width: 1, height: 1)
            picker.show(relativeTo: point, of: contentView, preferredEdge: .minY)
        }
    }

    func openDownloadFolder() throws(DownloadPreparationError) {
        let folder = try Self.prepareDownloadFolder(at: downloadPath, requireWritable: false)
        guard NSWorkspace.shared.open(folder) else {
            throw DownloadPreparationError(
                message: "Finder couldn’t open the download folder at \(folder.path).",
                recovery: .downloadFolder
            )
        }
    }

    // MARK: - Download Execution

    nonisolated static func jsRuntimeWaitInterval(
        runtime: JSRuntime?, setupInProgress: Bool, remaining: Duration
    ) -> Duration? {
        guard runtime == nil, setupInProgress, remaining > .zero else { return nil }
        return min(remaining, .milliseconds(200))
    }

    /// Bound each download's wait without cancelling setup shared by other items.
    private func prepareForMetadata(
        _ item: DownloadItem, activityToken: UUID, cookieSource: CookieSource
    ) async throws -> JSRuntime? {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(60))
        while true {
            try Task.checkCancellation()
            guard item.activityToken == activityToken else { throw CancellationError() }
            guard let interval = Self.jsRuntimeWaitInterval(
                runtime: jsRuntime, setupInProgress: isPreparingJSRuntime,
                remaining: clock.now.duration(to: deadline)
            ) else { break }

            if item.downloadStage.isEmpty {
                item.downloadStage = "Preparing JavaScript runtime…"
            }
            try await Task.sleep(for: interval)
        }

        item.downloadStage = ""
        if cookieSource == .browser {
            noteBrowserCookiesRead()
        }
        return jsRuntime
    }

    func startNextDownloads() {
        let slotsAvailable = maxConcurrentDownloads - activeCount
        guard slotsAvailable > 0 else { return }

        let queued = downloads.filter { $0.status == .queued }
        for item in queued.prefix(slotsAvailable) {
            beginDownload(item)
        }
    }

    private func beginDownload(_ item: DownloadItem) {
        item.status = .fetchingInfo
        let activityToken = UUID()
        item.activityToken = activityToken

        let url = item.url
        let ytdlp = self.ytdlpPath
        let downloadPath = self.downloadPath
        let cookieSrc = self.cookieSource
        let cookieBrowser = self.cookiesBrowser
        let configuredCookiePath = self.cookiesPath
        let formatStr = item.quality.formatString
        let outputFmt = item.quality.outputFormat
        let isAudioOnly = item.quality == .audioOnly

        let workerTask = Task.detached {
            guard !Task.isCancelled else { return }
            let dest: String
            let cookieFile: String
            do throws(DownloadPreparationError) {
                dest = try Self.prepareDownloadFolder(at: downloadPath).path
                cookieFile = cookieSrc == .file ? try Self.prepareCookieFile(at: configuredCookiePath) : configuredCookiePath
            } catch {
                await MainActor.run {
                    guard item.activityToken == activityToken else { return }
                    item.title = "Download couldn’t start"
                    item.status = .failed(error.message, recovery: error.recovery)
                    self.appendDiagnosticsEntry(
                        title: item.title,
                        url: url,
                        message: error.message,
                        cookieSource: cookieSrc,
                        cookieBrowser: cookieBrowser,
                        cookieFile: configuredCookiePath
                    )
                    item.workerTask = nil
                    self.startNextDownloads()
                }
                return
            }

            let metadataRuntime: JSRuntime?
            do {
                metadataRuntime = try await self.prepareForMetadata(
                    item, activityToken: activityToken, cookieSource: cookieSrc
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }

            // Read cookies straight from the browser on every download (exactly
            // like `yt-dlp --cookies-from-browser …`) so YouTube always sees a
            // fresh, unexpired session. We deliberately do NOT reuse an exported
            // snapshot file: a cached cookies.txt goes stale within hours and is
            // what was causing "Sign in to confirm you're not a bot" / 403
            // failures even with a logged-in browser.
            let metadata = Self.fetchMetadataSync(
                url: url,
                ytdlpPath: ytdlp,
                formatString: formatStr,
                runtime: metadataRuntime,
                cookieSource: cookieSrc,
                cookieBrowser: cookieBrowser,
                cookieFile: cookieFile
            )
            // Deno may have finished installing while yt-dlp fetched metadata.
            let (isStillCurrent, downloadRuntime) = await MainActor.run {
                (item.activityToken == activityToken, self.jsRuntime)
            }
            guard isStillCurrent, !Task.isCancelled else { return }

            await MainActor.run {
                guard item.activityToken == activityToken else { return }
                item.title = metadata.title
                item.duration = metadata.duration
                item.fileSize = metadata.fileSize
                item.status = .downloading
                item.downloadStage = "Starting…"
            }

            let process = Process()
            let pipe = Pipe()
            let errorPipe = Pipe()

            process.executableURL = URL(fileURLWithPath: ytdlp)
            process.environment = Self.shellEnvironment()

            var args = Self.jsRuntimeArgs(downloadRuntime)
            args += Self.cookieArgs(source: cookieSrc, browser: cookieBrowser, filePath: cookieFile)
            args += [
                "-f", formatStr,
                "--newline", "--progress", "--no-simulate",
                "--print", "after_move:filepath",
                "--no-quiet",
                "--no-colors",
                "--no-overwrites",
                "-P", dest,
                "-o", "%(title)s_%(timestamp>%Y%m%d_%H%M%S)s.%(ext)s",
            ]
            if !isAudioOnly {
                args += ["--merge-output-format", outputFmt]
            }
            args += ["--", url]

            process.arguments = args
            process.standardOutput = pipe
            process.standardError = errorPipe

            let canStartProcess = await MainActor.run {
                item.activityToken == activityToken
            }
            guard canStartProcess, !Task.isCancelled else { return }

            let processExited = AsyncStream<Void>.makeStream()
            process.terminationHandler = { _ in processExited.continuation.finish() }
            do {
                try process.run()
            } catch {
                await MainActor.run {
                    guard item.activityToken == activityToken else { return }
                    let message = "Cannot start yt-dlp: \(error.localizedDescription)"
                    item.status = .failed(message)
                    self.appendDiagnosticsEntry(
                        title: item.title,
                        url: item.url,
                        message: message,
                        cookieSource: cookieSrc,
                        cookieBrowser: cookieBrowser,
                        cookieFile: cookieFile
                    )
                    item.process = nil
                    item.workerTask = nil
                    self.startNextDownloads()
                }
                return
            }

            let shouldKeepProcess = await MainActor.run {
                guard item.activityToken == activityToken else { return false }
                item.process = process
                return true
            }
            guard shouldKeepProcess else {
                process.terminate()
                return
            }

            let state = ProcessOutputState()
            let stdoutClosed = AsyncStream<Void>.makeStream()

            DispatchQueue.global(qos: .utility).async {
                let handle = pipe.fileHandleForReading
                while true {
                    let data = handle.availableData
                    guard !data.isEmpty else { break }
                    let lines = state.appendToBuffer(data)
                    for line in lines {
                        let parsed = Self.parseLine(line)
                        if let path = parsed.filePath {
                            state.lastFilePath = path
                        }

                        // Parsing happens on this background reader thread. Hop to the
                        // main actor on any stage/merge transition, or on a rate-limited
                        // progress tick (~4/sec) that carries the latest progress, speed,
                        // ETA and file size together. This avoids the per-line flood that
                        // saturates the UI thread while keeping the live stats fresh.
                        let hasStageChange = parsed.isMerging || parsed.stage != nil
                        let emitProgress = parsed.progress.map { state.shouldEmitProgress($0) } ?? false
                        guard hasStageChange || emitProgress else { continue }

                        Task { @MainActor in
                            guard item.activityToken == activityToken, item.status.isActive else { return }
                            if emitProgress, let p = parsed.progress {
                                item.progress = p
                            }
                            if let s = parsed.speed { item.speed = s }
                            if let e = parsed.eta { item.eta = e }
                            if let f = parsed.fileSize { item.fileSize = f }
                            if parsed.isMerging {
                                item.status = .merging
                                item.downloadStage = "Merging video & audio…"
                                item.progress = 0.95
                            }
                            if let stage = parsed.stage {
                                item.downloadStage = stage
                            }
                        }
                    }
                }
                for line in state.flushBuffer() {
                    if let path = Self.parseLine(line).filePath {
                        state.lastFilePath = path
                    }
                }
                stdoutClosed.continuation.finish()
            }

            async let errorData: Data = withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: errorPipe.fileHandleForReading.readDataToEndOfFile())
                }
            }

            for await _ in processExited.stream {}
            // A fast process can exit while the stdout reader still has the destination line.
            for await _ in stdoutClosed.stream {}
            guard !Task.isCancelled else { return }

            let exitCode = process.terminationStatus
            let errData = await errorData
            let errStr = String(data: errData, encoding: .utf8) ?? ""
            if exitCode != 0 {
                let lines = errStr.components(separatedBy: .newlines)
                state.errorMessage = lines.last(where: { $0.hasPrefix("ERROR:") })
                    ?? lines.last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
            }

            let finalPath = state.lastFilePath
            let finalError = state.errorMessage

            await MainActor.run {
                guard item.activityToken == activityToken else { return }
                if exitCode == 0 {
                    item.status = .completed
                    item.progress = 1.0
                    item.speed = ""
                    item.eta = ""
                    item.downloadStage = ""
                    item.completedAt = Date()
                    if let fp = finalPath {
                        let resolvedPath = fp.hasPrefix("/") ? fp : "\(dest)/\(fp)"
                        item.filePath = resolvedPath
                        if let fileSize = Self.fileSizeForPath(resolvedPath) {
                            item.fileSize = fileSize
                        }
                    }
                    self.sendNotification(title: "Download Complete", body: item.title)
                } else if item.status != .cancelled {
                    let message = finalError ?? "yt-dlp exited with code \(exitCode)"
                    let safariPermissionDenied = errStr.components(separatedBy: .newlines)
                        .contains(where: Self.isCookiePermissionError)
                    let recovery = Self.recoveryForDownloadError(message, cookieSource: cookieSrc)
                        ?? (safariPermissionDenied ? .fullDiskAccess : nil)
                    item.status = .failed(message, recovery: recovery)
                    self.appendDiagnosticsEntry(
                        title: item.title,
                        url: item.url,
                        message: message,
                        rawError: errStr,
                        cookieSource: cookieSrc,
                        cookieBrowser: cookieBrowser,
                        cookieFile: cookieFile
                    )
                }
                item.process = nil
                item.workerTask = nil
                self.saveSettings()
                self.startNextDownloads()
            }
        }

        item.workerTask = workerTask
    }

    // MARK: - Output Parsing

    nonisolated static func parseLine(_ line: String) -> ParsedLine {
        var result = ParsedLine()

        if line.hasPrefix("/") {
            result.filePath = line
            return result
        }

        if line.contains("[download]") && line.contains("%") {
            let pattern = #"\[download\]\s+([\d.]+)%\s+of\s+~?\s*([\d.]+\S+)\s+at\s+(\S+)\s+ETA\s+(\S+)"#
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line))
            {
                if let r = Range(match.range(at: 1), in: line), let p = Double(line[r]) {
                    result.progress = p / 100.0
                }
                if let r = Range(match.range(at: 2), in: line) {
                    result.fileSize = String(line[r])
                }
                if let r = Range(match.range(at: 3), in: line) {
                    let s = String(line[r])
                    result.speed = s == "Unknown" ? "" : s
                }
                if let r = Range(match.range(at: 4), in: line) {
                    let e = String(line[r])
                    result.eta = e == "Unknown" ? "" : e
                }
            }
        }

        if line.contains("[download] Destination:") {
            let dest = line
                .replacingOccurrences(of: "[download] Destination: ", with: "")
                .trimmingCharacters(in: .whitespaces)
            if !dest.isEmpty {
                result.filePath = dest
            }
            if dest.contains(".f") && (dest.hasSuffix(".mp4") || dest.hasSuffix(".webm")) {
                result.stage = "Downloading video…"
            } else if dest.hasSuffix(".m4a") || dest.hasSuffix(".webm") || dest.hasSuffix(".opus") {
                result.stage = "Downloading audio…"
            }
        }

        if line.contains("[Merger] Merging formats into") {
            result.isMerging = true
            if let start = line.range(of: "\""), let end = line[start.upperBound...].range(of: "\"") {
                result.filePath = String(line[start.upperBound..<end.lowerBound])
            }
        }

        if line.contains("has already been downloaded") {
            result.progress = 1.0
            result.stage = "Already downloaded"
        }

        return result
    }

    // MARK: - Title Fetching

    nonisolated static func fetchMetadataSync(
        url: String,
        ytdlpPath: String,
        formatString: String,
        runtime: JSRuntime?,
        cookieSource: CookieSource = .none, cookieBrowser: BrowserChoice = .chrome, cookieFile: String = ""
    ) -> VideoMetadata {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: ytdlpPath)
        var args = jsRuntimeArgs(runtime)
        args += cookieArgs(source: cookieSource, browser: cookieBrowser, filePath: cookieFile)
        args += [
            "-f", formatString,
            "--print", "title",
            "--print", "duration_string",
            "--print", "filesize",
            "--print", "filesize_approx",
            "--no-download",
            "--no-warnings",
            "--", url,
        ]
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.environment = shellEnvironment()

        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(data: data, encoding: .utf8) ?? ""
            return parseMetadataOutput(output)
        } catch {
            return VideoMetadata(title: "Unknown Title", duration: "", fileSize: "")
        }
    }

    nonisolated static func parseMetadataOutput(_ output: String) -> VideoMetadata {
        let lines = output.components(separatedBy: .newlines)
        let title = sanitizedMetadataValue(lines[safe: 0]) ?? "Unknown Title"
        let duration = sanitizedMetadataValue(lines[safe: 1]) ?? ""
        let fileSize = [lines[safe: 2], lines[safe: 3]]
            .compactMap(sanitizedMetadataValue)
            .compactMap(formattedByteCount)
            .first ?? ""

        return VideoMetadata(title: title, duration: duration, fileSize: fileSize)
    }

    nonisolated static func sanitizedMetadataValue(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "NA"
        else {
            return nil
        }
        return trimmed
    }

    nonisolated static func formattedByteCount(_ rawValue: String) -> String? {
        guard let bytes = Int64(rawValue) else {
            return nil
        }

        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }

    nonisolated static func fileSizeForPath(_ path: String) -> String? {
        guard
            let attributes = try? FileManager.default.attributesOfItem(atPath: path),
            let fileSize = attributes[.size] as? NSNumber
        else {
            return nil
        }

        return formattedByteCount(fileSize.stringValue)
    }

    nonisolated static func exportBrowserCookiesSync(
        ytdlpPath: String,
        browser: BrowserChoice,
        outputPath: String,
        urlHint: String
    ) -> BrowserCookieExportResult {
        let parentDirectory = URL(fileURLWithPath: outputPath).deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: parentDirectory, withIntermediateDirectories: true)
        } catch {
            return BrowserCookieExportResult(
                cookieText: nil,
                errorMessage: "Couldn’t create the cookie preview folder at \(parentDirectory.path). \(error.localizedDescription)"
            )
        }

        let process = Process()
        let errorPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: ytdlpPath)
        process.arguments = [
            "--cookies-from-browser", browser.rawValue,
            "--cookies", outputPath,
            "--skip-download",
            "--", urlHint,
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        process.environment = shellEnvironment()

        do {
            try process.run()
            let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let errorText = String(data: errorData, encoding: .utf8) ?? ""

            if process.terminationStatus == 0,
               let cookieData = try? Data(contentsOf: URL(fileURLWithPath: outputPath)),
               let cookieText = String(data: cookieData, encoding: .utf8),
               !cookieText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                return BrowserCookieExportResult(cookieText: cookieText, errorMessage: nil)
            }

            let message = errorText
                .components(separatedBy: .newlines)
                .last(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
                ?? "Failed to export browser cookies."
            return BrowserCookieExportResult(cookieText: nil, errorMessage: message)
        } catch {
            return BrowserCookieExportResult(cookieText: nil, errorMessage: error.localizedDescription)
        }
    }

    nonisolated static func readBrowserCookiesCacheSync(path: String) -> (text: String, cachedAt: Date?)? {
        guard FileManager.default.fileExists(atPath: path),
              let cookieData = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let cookieText = String(data: cookieData, encoding: .utf8)
        else {
            return nil
        }

        let trimmed = cookieText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let cachedAt: Date?
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let modified = attrs[.modificationDate] as? Date
        {
            cachedAt = modified
        } else {
            cachedAt = nil
        }

        return (cookieText, cachedAt)
    }

    nonisolated static func makeDiagnosticsEntry(
        title: String,
        url: String,
        message: String,
        rawError: String = "",
        cookieSource: CookieSource,
        cookieBrowser: BrowserChoice,
        cookieFile: String,
        timestamp: Date = Date()
    ) -> String {
        var lines = [
            "[\(timestamp.formatted(date: .numeric, time: .standard))] \(title)",
            "URL: \(url)",
            "Error: \(message)",
            "Cookies: \(cookieDescription(source: cookieSource, browser: cookieBrowser, filePath: cookieFile))",
        ]

        if let hint = failureHint(message: message, cookieSource: cookieSource) {
            lines.append("Hint: \(hint)")
        }

        let trimmedError = rawError.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedError.isEmpty {
            lines.append("Raw yt-dlp output:")
            lines.append(trimmedError)
        }

        return lines.joined(separator: "\n")
    }

    nonisolated static func cookieDescription(source: CookieSource, browser: BrowserChoice, filePath: String) -> String {
        switch source {
        case .none:
            return "None"
        case .browser:
            return "From Browser (\(browser.displayName), fetched fresh on each download)"
        case .file:
            let filename = filePath.isEmpty ? "No file selected" : URL(fileURLWithPath: filePath).lastPathComponent
            return "From File (\(filename))"
        }
    }

    nonisolated static func failureHint(message: String, cookieSource: CookieSource) -> String? {
        switch recoveryForDownloadError(message, cookieSource: cookieSource) {
        case .fullDiskAccess:
            return "macOS blocked this app from reading the browser's cookies. Open System Settings → Privacy & Security → Full Disk Access, add and enable \"yt-dlp-mac\", then FULLY QUIT (⌘Q) and reopen the app — the permission only applies to a freshly launched app. Granting access to the yt-dlp binary alone does not work: macOS checks the app that launches yt-dlp, so the app itself needs the permission. Safari in particular keeps its cookies in a protected location, so Full Disk Access is required."
        case .cookies(let hint):
            return hint
        case .downloadFolder:
            return "Check the download folder permissions or choose a different folder before retrying."
        case nil:
            return nil
        }
    }

    nonisolated static func recoveryForDownloadError(_ message: String, cookieSource: CookieSource) -> DownloadRecovery? {
        let lowered = message.lowercased()
        if lowered.contains("unable to create directory") || lowered.contains("unable to open for writing") {
            return .downloadFolder
        }
        if isCookiePermissionError(message) {
            return .fullDiskAccess
        }

        let networkBlock = lowered.contains("http error 403") || lowered.contains("403 forbidden")
        let authenticationRequired = [
            "sign in to", "log in to", "login required", "age-restricted", "confirm your age", "private video",
            "not a bot", "members-only", "join this channel",
        ].contains { lowered.contains($0) }
        let cookiesUnavailable = [
            "cookie database", "cookies database", "cookie file", "cookies file", "no cookies",
            "cookies are no longer valid", "cookies have expired", "expired cookies",
            "failed to load cookies", "could not read cookies", "failed to decrypt cookies",
        ].contains { lowered.contains($0) }
        guard networkBlock || authenticationRequired || cookiesUnavailable else { return nil }

        switch cookieSource {
        case .browser:
            return .cookies(hint: "Confirm you’re signed in and can play the video in the selected browser, then retry to read its cookies again. You can change the browser in Cookie Settings.")
        case .file:
            let replacement = "Select a fresh cookies.txt file or switch to From Browser, then retry."
            return .cookies(hint: networkBlock ? "This often means the exported cookies file is stale. \(replacement)" : replacement)
        case .none:
            return .cookies(hint: "Public videos usually work without cookies. Cookies are an optional fallback for bot checks. For restricted videos, choose a signed-in browser with access in Cookie Settings, then retry.")
        }
    }

    // MARK: - Notifications

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        notifications?.add(request)
    }

    // MARK: - URL Validation

    nonisolated static func isValidYouTubeURL(_ url: String) -> Bool {
        let patterns = [
            #"youtube\.com/watch\?.*v="#,
            #"youtu\.be/"#,
            #"youtube\.com/shorts/"#,
            #"youtube\.com/playlist\?"#,
            #"youtube\.com/live/"#,
        ]
        let lowered = url.lowercased()
        return patterns.contains { (try? NSRegularExpression(pattern: $0))?.firstMatch(
            in: lowered, range: NSRange(lowered.startIndex..., in: lowered)
        ) != nil }
    }

    nonisolated static func extractYouTubeURL(from text: String) -> String? {
        extractYouTubeURLs(from: text).first
    }

    /// Returns every YouTube URL found in the text, in order of appearance.
    nonisolated static func extractYouTubeURLs(from text: String) -> [String] {
        let pattern = #"https?://(?:www\.)?(?:youtube\.com/(?:watch\?[^\s]+|shorts/[^\s]+|live/[^\s]+|playlist\?[^\s]+)|youtu\.be/[^\s]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            Range(match.range, in: text).map { String(text[$0]) }
        }
    }
}

private extension Array {
    nonisolated subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
