//
//  ytdlmcTests.swift
//  ytdlmcTests
//
//  Created by Eason Smith on 09/03/2026.
//

import Foundation
import Testing
@testable import yt_dlp_mac

struct ytdlmcTests {

    @Test func explicitCookieChoiceSurvivesRelaunch() {
        let path = "/tmp/old cookies.txt"
        #expect(DownloadManager.savedCookieSource("None", filePath: path) == .none)
        #expect(DownloadManager.savedCookieSource("From Browser", filePath: path) == .browser)
        #expect(DownloadManager.savedCookieSource(nil, filePath: path) == .file)
        #expect(DownloadManager.savedCookieSource(nil, filePath: "") == .none)
        #expect(DownloadManager.cookieArgs(source: .none, browser: .chrome, filePath: path).isEmpty)
    }

    @Test func finalPathSurvivesSplitUTF8AndMissingNewline() {
        let state = ProcessOutputState()
        let path = "/tmp/100% clips/演示.mp4"
        let bytes = Data(path.utf8)
        let split = "/tmp/100% clips/".utf8.count + 1
        #expect(state.appendToBuffer(bytes.prefix(split)).isEmpty)
        #expect(state.appendToBuffer(bytes.dropFirst(split)).isEmpty)
        #expect(state.flushBuffer().map { DownloadManager.parseLine($0).filePath } == [path])
        #expect(state.appendToBuffer(Data((path + "\n" + path + "\n").utf8)) == [path, path])
    }

    // Run with TEST_RUNNER_TEST_DENO_INSTALL=1 xcodebuild test … to exercise GitHub downloads.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TEST_DENO_INSTALL"] == "1"))
    func installLiveDenoInTemporaryFolder() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let dest = JSRuntime(name: "deno", path: root.appendingPathComponent("deno").path)
        let result = try await JSRuntime.installDeno(currentVersion: nil, destination: dest)
        #expect(result?.runtime.path == dest.path)
        #expect(dest.supportedVersion(DownloadManager.getVersionSync(executablePath: dest.path)) != nil)
    }


    @MainActor
    @Test func retryAfterMissingCookiesCapturesFastExit() async throws {
        let id = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: id))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: root)
        }
        let executable = root.appendingPathComponent("yt-dlp")
        let script = """
        #!/bin/sh
        case " $* " in
            *" --cookies-from-browser firefox "*) ;;
            *) exit 1 ;;
        esac
        case " $* " in
            *" --no-download "*) printf 'Test video\\n0:10\\n100\\nNA\\n' ;;
            *) printf '/tmp/Test video.mp4' ;;
        esac
        """
        try Data(script.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        defaults.set(executable.path, forKey: "ytdlpPath")
        defaults.set(root.appendingPathComponent("New folder").path, forKey: "downloadPath")
        defaults.set(root.appendingPathComponent("missing.txt").path, forKey: "cookiesPath")
        let manager = DownloadManager(defaults: defaults, notifications: nil)
        manager.addDownload(url: "https://www.youtube.com/watch?v=test")
        let item = try #require(manager.downloads.first)
        await item.workerTask?.value
        guard case .failed(_, .cookies) = item.status else {
            Issue.record("The missing file should offer cookie recovery")
            return
        }
        manager.cookieSource = .browser
        manager.cookiesBrowser = .firefox
        manager.retryDownload(item)
        await item.workerTask?.value
        #expect(item.status == .completed)
        #expect(item.title == "Test video")
        #expect(item.filePath == "/tmp/Test video.mp4")
    }

    @Test func jsRuntimeArgsKeepTheExecutablePathInOneArgument() async throws {
        let deno = JSRuntime(name: "deno", path: "/tmp/Application Support/yt-dlp-mac/deno")
        let node = JSRuntime(name: "node", path: "/usr/local/bin/node")

        #expect(DownloadManager.jsRuntimeArgs(deno) == ["--js-runtimes", "deno:/tmp/Application Support/yt-dlp-mac/deno"])
        #expect(DownloadManager.jsRuntimeArgs(node) == ["--js-runtimes", "node:/usr/local/bin/node"])
    }

    @Test func jsRuntimeArgsAreEmptyWhileUnavailable() async throws {
        #expect(DownloadManager.jsRuntimeArgs(nil).isEmpty)
    }

    @Test func runtimeWaitSkipsResolvedAndFinishedSetup() async throws {
        let node = JSRuntime(name: "node", path: "/usr/local/bin/node")
        let updating = DownloadManager.jsRuntimeWaitInterval(
            runtime: node, setupInProgress: true, remaining: .seconds(60)
        )
        let failed = DownloadManager.jsRuntimeWaitInterval(
            runtime: nil, setupInProgress: false, remaining: .seconds(60)
        )

        #expect(updating == nil)
        #expect(failed == nil)
    }

    @Test func runtimeWaitRespectsTheDeadlineDuringSetup() async throws {
        let interval = DownloadManager.jsRuntimeWaitInterval(
            runtime: nil, setupInProgress: true, remaining: .seconds(60)
        )
        let lastInterval = DownloadManager.jsRuntimeWaitInterval(
            runtime: nil, setupInProgress: true, remaining: .milliseconds(10)
        )
        let timedOut = DownloadManager.jsRuntimeWaitInterval(
            runtime: nil, setupInProgress: true, remaining: .zero
        )

        #expect(interval == Duration.milliseconds(200))
        #expect(lastInterval == Duration.milliseconds(10))
        #expect(timedOut == nil)
    }

    @Test func denoAssetMatchesHardwareIncludingRosetta() async throws {
        let appleSilicon = "deno-aarch64-apple-darwin.zip"
        let intel = "deno-x86_64-apple-darwin.zip"

        #expect(JSRuntime.denoAssetName(machine: "arm64", translated: false) == appleSilicon)
        #expect(JSRuntime.denoAssetName(machine: "x86_64", translated: true) == appleSilicon)
        #expect(JSRuntime.denoAssetName(machine: "x86_64", translated: false) == intel)
        #expect(JSRuntime.denoAssetName(machine: "unknown", translated: false) == nil)
    }

    @Test func runtimeVersionSkipsUnsupportedOrBrokenExecutables() async throws {
        let deno = JSRuntime(name: "deno", path: "/tmp/deno")
        let node = JSRuntime(name: "node", path: "/tmp/node")

        #expect(deno.supportedVersion("deno 2.3.0 (stable, release, aarch64-apple-darwin)\nv8 13.6") == "2.3.0")
        #expect(deno.supportedVersion("deno 2.10.0") == "2.10.0")
        #expect(deno.supportedVersion("deno 2.2.9") == nil)
        #expect(deno.supportedVersion("deno unknown") == nil)
        #expect(node.supportedVersion("v22.0.0") == "22.0.0")
        #expect(node.supportedVersion("v20.19.0") == nil)
        #expect(node.supportedVersion("") == nil)
    }

    @Test func noCookieHintTreatsCookiesAsOptional() async throws {
        for message in ["HTTP Error 403: Forbidden", "Sign in to confirm you're not a bot"] {
            let hint = try #require(DownloadManager.failureHint(message: message, cookieSource: .none))
            #expect(hint.contains("without cookies"))
            #expect(hint.contains("Cookies are an optional fallback"))
            #expect(!hint.contains("needs cookies"))
        }
    }

    @Test func parseMetadataOutputUsesDurationAndExactFileSize() async throws {
        let metadata = DownloadManager.parseMetadataOutput(
            """
            Sample Video
            12:34
            10485760
            12582912
            """
        )

        #expect(metadata.title == "Sample Video")
        #expect(metadata.duration == "12:34")
        #expect(metadata.fileSize == "10.5 MB")
    }

    @Test func parseMetadataOutputFallsBackToApproximateFileSize() async throws {
        let metadata = DownloadManager.parseMetadataOutput(
            """
            Sample Video
            03:21
            NA
            5242880
            """
        )

        #expect(metadata.title == "Sample Video")
        #expect(metadata.duration == "03:21")
        #expect(metadata.fileSize == "5.2 MB")
    }

    @Test func diagnosticsEntryIncludesCookieSpecificHint() async throws {
        let entry = DownloadManager.makeDiagnosticsEntry(
            title: "Blocked Video",
            url: "https://www.youtube.com/watch?v=blocked",
            message: "ERROR: unable to download video data: HTTP Error 403: Forbidden",
            rawError: "Trace line",
            cookieSource: .file,
            cookieBrowser: .chrome,
            cookieFile: "/tmp/cookies.txt",
            timestamp: Date(timeIntervalSince1970: 0)
        )

        #expect(entry.contains("Error: ERROR: unable to download video data: HTTP Error 403: Forbidden"))
        #expect(entry.contains("Cookies: From File (cookies.txt)"))
        #expect(entry.contains("Hint: This often means the exported cookies file is stale."))
        #expect(entry.contains("Raw yt-dlp output:\nTrace line"))
    }

    @Test func preparesMissingNestedDownloadFolder() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        let folder = root.appendingPathComponent("Videos/YouTube Clips 100%", isDirectory: true)

        #expect(try DownloadManager.prepareDownloadFolder(at: folder.path).path == folder.path)
        #expect(try DownloadManager.prepareDownloadFolder(at: folder.path).path == folder.path)
        #expect(fileManager.fileExists(atPath: folder.path))
    }

    @Test func restoresPreviouslySavedPercentEncodedPath() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: root) }
        let folder = root.appendingPathComponent("YouTube Clips", isDirectory: true)
        let legacyPath = root.path + "/YouTube%20Clips"
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)

        #expect(DownloadManager.restoreLegacyPath(legacyPath) == folder.path)
        try fileManager.createDirectory(atPath: legacyPath, withIntermediateDirectories: false)
        #expect(DownloadManager.restoreLegacyPath(legacyPath) == legacyPath)
    }

    @Test func reportsDownloadFolderBlockedByAFile() throws {
        let fileManager = FileManager.default
        let file = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("keep this file".utf8).write(to: file)
        defer { try? fileManager.removeItem(at: file) }

        #expect(throws: DownloadPreparationError.self) {
            try DownloadManager.prepareDownloadFolder(at: file.path())
        }
        #expect(throws: DownloadPreparationError.self) {
            try DownloadManager.prepareDownloadFolder(at: file.appendingPathComponent("Videos").path())
        }
        #expect(try Data(contentsOf: file) == Data("keep this file".utf8))
    }

    @Test func reportsFolderCreationDeniedByPermissions() throws {
        let fileManager = FileManager.default
        let parent = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: false)
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path())
            try? fileManager.removeItem(at: parent)
        }
        try fileManager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: parent.path())

        #expect(throws: DownloadPreparationError.self) {
            try DownloadManager.prepareDownloadFolder(at: parent.path())
        }
        #expect(throws: DownloadPreparationError.self) {
            try DownloadManager.prepareDownloadFolder(at: parent.appendingPathComponent("Videos").path())
        }
    }

    @Test func missingCookieFileOffersCookieRecovery() throws {
        let fileManager = FileManager.default
        let file = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("# Netscape HTTP Cookie File\n".utf8).write(to: file)
        defer { try? fileManager.removeItem(at: file) }

        #expect(try DownloadManager.prepareCookieFile(at: file.path()) == file.path())
        try fileManager.removeItem(at: file)

        do {
            _ = try DownloadManager.prepareCookieFile(at: file.path())
            Issue.record("A deleted cookie file should stop download preparation")
        } catch {
            guard case .cookies(let hint) = error.recovery else {
                Issue.record("Expected an action that opens Cookie Settings")
                return
            }
            #expect(hint.contains("From Browser"))
        }
        #expect(!fileManager.fileExists(atPath: file.path()))
    }

    @Test func browserRetryGuidanceAndSafariPermissionAction() {
        let signIn = "ERROR: [youtube] Sign in to confirm you’re not a bot"
        let missingDatabase = "ERROR: could not find chrome cookies database"
        let blockedSafari = "ERROR: [Errno 1] Operation not permitted: Cookies.binarycookies"

        guard case .cookies(let hint) = DownloadManager.recoveryForDownloadError(signIn, cookieSource: .browser) else {
            Issue.record("Expected cookie recovery for the YouTube sign-in prompt")
            return
        }
        #expect(hint.contains("retry to read its cookies again"))
        #expect(DownloadManager.recoveryForDownloadError(missingDatabase, cookieSource: .browser) != nil)
        #expect(DownloadManager.recoveryForDownloadError(blockedSafari, cookieSource: .browser) == .fullDiskAccess)
        #expect(DownloadManager.recoveryForDownloadError("ERROR: Video unavailable", cookieSource: .none) == nil)
    }

}
