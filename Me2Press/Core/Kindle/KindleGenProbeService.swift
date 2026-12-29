//
//  KindleGenProbeService.swift
//  Me2Press
//
//  Probes kindlegen readiness without blocking cooperative executor threads.
//

import Foundation

struct KindleGenProbeResult: Sendable, Equatable {
    let version: String
    let failure: KindleGenProbeFailure?

    var isReady: Bool { failure == nil }
}

enum KindleGenProbeFailure: Sendable, Equatable {
    case missing
    case notExecutable
    case launchFailed(String)
    case timedOut
    case unrecognizedVersion
    case cancelled

    var description: String {
        switch self {
        case .missing: String(localized: "kindlegen.failure.missing")
        case .notExecutable: String(localized: "kindlegen.failure.not_executable")
        case .launchFailed(let reason): String(localized: "kindlegen.failure.launch \(reason)")
        case .timedOut: String(localized: "kindlegen.failure.timeout")
        case .unrecognizedVersion: String(localized: "kindlegen.failure.version")
        case .cancelled: String(localized: "log.cancelled")
        }
    }

    var recoverySuggestion: String {
        switch self {
        case .missing, .notExecutable, .unrecognizedVersion:
            String(localized: "kindlegen.recovery.select")
        case .launchFailed:
            String(localized: "kindlegen.recovery.launch")
        case .timedOut:
            String(localized: "kindlegen.recovery.timeout")
        case .cancelled:
            ""
        }
    }
}

actor KindleGenProbeService {
    func probe(executableURL: URL, timeout: Duration = .seconds(5)) async -> KindleGenProbeResult {
        if Task.isCancelled {
            return KindleGenProbeResult(version: "", failure: .cancelled)
        }
        guard FileManager.default.fileExists(atPath: executableURL.path) else {
            return KindleGenProbeResult(version: "", failure: .missing)
        }
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            return KindleGenProbeResult(version: "", failure: .notExecutable)
        }

        let process = Process()
        process.executableURL = executableURL
        process.arguments = ["-locale", "en"]

        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            guard !Task.isCancelled, process.isRunning else { return false }
            process.terminate()
            return true
        }
        defer { timeoutTask.cancel() }

        let output: String
        do {
            output = try await process.runCapturingOutput()
        } catch is CancellationError {
            return KindleGenProbeResult(version: "", failure: .cancelled)
        } catch {
            return KindleGenProbeResult(version: "", failure: .launchFailed(error.localizedDescription))
        }

        timeoutTask.cancel()
        if await timeoutTask.value {
            return KindleGenProbeResult(version: "", failure: .timedOut)
        }

        let version = output
            .components(separatedBy: .newlines)
            .first(where: { $0.contains("Amazon kindlegen") }) ?? ""

        if version.isEmpty {
            return KindleGenProbeResult(version: "", failure: .unrecognizedVersion)
        }

        return KindleGenProbeResult(version: version, failure: nil)
    }
}
