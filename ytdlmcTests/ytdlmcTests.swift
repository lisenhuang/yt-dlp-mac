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
