//
//  KindleGenRunner.swift
//  Me2Press
//
//  Asynchronously runs kindlegen CLI tool.
//  Supports cooperative Task cancellation: cancelling the task sends SIGTERM to kindlegen.
//

import Foundation

nonisolated struct KindleGenConversionResult: Sendable {
    let outputURL: URL
    let warnings: [String]
}

actor KindleGenRunner {
    let kindlegenPath: URL

    init(kindlegenPath: URL) {
        self.kindlegenPath = kindlegenPath
    }

    func convert(epubPath: URL) async throws -> KindleGenConversionResult {
        try Task.checkCancellation()
        // 629_145_600 = 600 MB — mirrors the threshold KCC uses for the same kindlegen restriction.
        let epubSize = (try? FileManager.default.attributesOfItem(atPath: epubPath.path)[.size] as? Int) ?? 0
        if epubSize >= 629_145_600 {
            throw Me2PressError.epubTooLarge(output: "")
        }

        let targetMobiPath = epubPath.deletingPathExtension().appendingPathExtension("mobi")
        // Each conversion owns a fresh workspace. Never remove a sibling of a user EPUB.
        guard !FileManager.default.fileExists(atPath: targetMobiPath.path) else {
            throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: targetMobiPath.path])
        }

        let process = Process()
        // KindleGen leaves extracted mobi-* folders behind when terminated.
        // Keep them inside this job's workspace so its cleanup owns them too.
        var environment = ProcessInfo.processInfo.environment
        environment["TMPDIR"] = epubPath.deletingLastPathComponent().path + "/"
        process.environment = environment
        process.executableURL = kindlegenPath
        process.arguments = ["-dont_append_source", "-locale", "zh", epubPath.path]

        let outputStr = try await process.runCapturingOutput()
        let exitCode = process.terminationStatus

        // Propagate cancellation immediately; do not act on kindlegen output after termination.
        try Task.checkCancellation()

        // IMPORTANT: kindlegen exit code semantics differ from Unix conventions.
        // 0 = success, 1 = converted with warnings (output file is still valid), 2 = fatal error.
        // Treat exit code 1 as success to avoid discarding valid output.
        if exitCode == 0 || exitCode == 1 {
            guard FileManager.default.fileExists(atPath: targetMobiPath.path) else {
                throw Me2PressError.kindlegenFailed(
                    exitCode: exitCode,
                    output: outputStr + "\n" + String(localized: "error.kindlegen_no_output")
                )
            }
            var warnings: [String] = []
            outputStr.enumerateLines { line, _ in
                if line.contains("W"), line.range(of: #"\bW\d{5}\b"#, options: .regularExpression) != nil {
                    warnings.append(line)
                }
            }
            if exitCode == 1, warnings.isEmpty {
                warnings = [outputStr.isEmpty ? String(localized: "warning.kindlegen") : outputStr]
            }
            return KindleGenConversionResult(outputURL: targetMobiPath, warnings: warnings)
        }
        // E23026 is kindlegen's own "source file too large" error; surface it as the typed case
        // rather than a generic kindlegenFailed so the UI can show a targeted recovery message.
        if outputStr.contains("E23026") {
            throw Me2PressError.epubTooLarge(output: outputStr)
        }

        throw Me2PressError.kindlegenFailed(exitCode: exitCode, output: outputStr)
    }
}
