import CryptoKit
import Darwin
import Foundation

nonisolated struct JSRuntime: Sendable {
    let name: String
    let path: String

    nonisolated static let managedDeno = JSRuntime(
        name: "deno",
        path: URL.applicationSupportDirectory.appendingPathComponent("yt-dlp-mac/deno").path
    )

    /// Probe once off the main actor. An older runtime may be executable but
    /// unable to run yt-dlp's YouTube challenge solver.
    nonisolated static func resolve() -> (runtime: JSRuntime, version: String)? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let directories = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
        var candidates = [managedDeno, JSRuntime(name: "deno", path: "\(home)/.deno/bin/deno")]
        for name in ["deno", "node"] {
            candidates += directories.map { JSRuntime(name: name, path: "\($0)/\(name)") }
        }
        for runtime in candidates where FileManager.default.isExecutableFile(atPath: runtime.path) {
            let output = DownloadManager.getVersionSync(executablePath: runtime.path)
            if let version = runtime.supportedVersion(output) {
                return (runtime, version)
            }
        }
        return nil
    }

    /// Minimum versions from https://github.com/yt-dlp/yt-dlp/wiki/EJS
    nonisolated func supportedVersion(_ output: String) -> String? {
        let prefix = name == "deno" ? "deno " : "v"
        let minimum = name == "deno" ? "2.3.0" : "22.0.0"
        guard output.hasPrefix(prefix),
              let version = output.dropFirst(prefix.count).split(whereSeparator: \.isWhitespace).first
        else { return nil }

        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ Int($0) != nil }),
              String(version).compare(minimum, options: .numeric) != .orderedAscending
        else { return nil }
        return String(version)
    }

    nonisolated static func denoAssetName(machine: String, translated: Bool) -> String? {
        switch machine {
        case "arm64", "aarch64":
            return "deno-aarch64-apple-darwin.zip"
        case "x86_64":
            return translated ? "deno-aarch64-apple-darwin.zip" : "deno-x86_64-apple-darwin.zip"
        default:
            return nil
        }
    }

    private nonisolated static func currentDenoAsset() -> String? {
        var system = utsname()
        guard uname(&system) == 0 else { return nil }
        let machine = withUnsafeBytes(of: system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }

        // Rosetta reports x86_64 to uname, but can launch native arm64 children.
        var translated: Int32 = 0
        var size = MemoryLayout.size(ofValue: translated)
        let isTranslated = sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0 && translated == 1
        return denoAssetName(machine: machine, translated: isTranslated)
    }

    nonisolated static func installDeno(
        currentVersion: String?, destination: JSRuntime = managedDeno
    ) async throws -> (runtime: JSRuntime, version: String)? {
        guard let name = currentDenoAsset(),
              let release = await DownloadManager.fetchLatestRelease(repository: "denoland/deno"),
              release.tag_name.hasPrefix("v"),
              let version = managedDeno.supportedVersion("deno " + release.tag_name.dropFirst()),
              let digest = release.assets.first(where: { $0.name == name })?.digest,
              let url = URL(string: "https://github.com/denoland/deno/releases/download/v\(version)/\(name)")
        else { return nil }
        if let currentVersion, version.compare(currentVersion, options: .numeric) != .orderedDescending {
            return nil
        }

        let (archive, response) = try await URLSession.shared.download(from: url)
        let files = FileManager.default
        defer { try? files.removeItem(at: archive) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        // Verify the exact release asset before extracting or executing any code.
        let data = try Data(contentsOf: archive, options: .mappedIfSafe)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard digest == "sha256:" + hash else { return nil }

        let directory = URL(fileURLWithPath: destination.path).deletingLastPathComponent()
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appendingPathComponent(".deno-\(UUID().uuidString)")
        defer { try? files.removeItem(at: staged) }

        // Stream just the root entry into a fresh file. No archive paths, links
        // or extended attributes (including quarantine) are copied to disk.
        guard files.createFile(atPath: staged.path, contents: nil) else { return nil }
        let output = try FileHandle(forWritingTo: staged)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", archive.path, "deno"]
        unzip.standardInput = FileHandle.nullDevice
        unzip.standardOutput = output
        unzip.standardError = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        try output.close()
        guard unzip.terminationStatus == 0 else { return nil }

        // Validate before the same-directory atomic rename so even a failed
        // update leaves the working executable available to active downloads.
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: staged.path)
        let outputVersion = DownloadManager.getVersionSync(executablePath: staged.path)
        guard managedDeno.supportedVersion(outputVersion) == version,
              rename(staged.path, destination.path) == 0
        else { return nil }
        return (destination, version)
    }
}
