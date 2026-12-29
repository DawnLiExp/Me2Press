import Dispatch
import Foundation

extension Process {
    /// Cancellation must not release the workspace until the tool has exited.
    @concurrent
    func runCancellable() async throws {
        try Task.checkCancellation()
        try run()
        defer { terminationHandler = nil }

        // Foundation also calls a handler installed after exit. Register cancellation
        // after launch so a cancellation during run() targets a running process.
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                terminationHandler = { _ in continuation.resume() }
            }
        } onCancel: {
            if self.isRunning { self.terminate() }
        }
        try Task.checkCancellation()
    }

    /// Drain both streams concurrently with the child, including on cancellation.
    @concurrent
    func runCapturingOutput() async throws -> String {
        let pipe = Pipe()
        standardOutput = pipe
        standardError = pipe
        async let output = Self.readOutput(pipe.fileHandleForReading)
        do {
            try await runCancellable()
        } catch {
            // On launch failure Foundation has not closed the parent's write end.
            try? pipe.fileHandleForWriting.close()
            throw error
        }
        return await output
    }

    private nonisolated static func readOutput(_ handle: FileHandle) async -> String {
        // FileHandle.AsyncBytes can serialize reads across unrelated pipes. A
        // silent child must not block another job's diagnostics or completion.
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let data = (try? handle.readToEnd()) ?? Data()
                var output = ""
                String(decoding: data, as: UTF8.self).enumerateLines { line, _ in
                    output += line + "\n"
                }
                continuation.resume(returning: output)
            }
        }
    }
}
