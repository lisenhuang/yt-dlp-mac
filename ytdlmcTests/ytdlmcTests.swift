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

}
