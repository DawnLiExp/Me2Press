import Foundation
import Testing
@testable import Me2Press

struct EmbeddedComicCLITests {
    @Test("The embedded CLI cancels its child and reports queued jobs in order", arguments: ["INT", "TERM"])
    func cancel(signal: String) async throws {
        try await TestFileSystem.withTemporaryDirectory { directory in
            let tool = try TestFileSystem.writeExecutableScript("""
            test "$TMPDIR" = "${4%/*}/"
            mkdir "$TMPDIR/mobi-test"
            echo $$ > "$0.pid"
            kill -\(signal) "$PPID"
            exec /bin/sleep 5
            """, in: directory)
            let ids = ["running", "queued"]
            let jobs = try ids.map { id in
                let source = try TestFileSystem.createDirectory(named: id, in: directory)
                _ = try TestFileSystem.writeImage(named: "1.jpg", in: source)
                return ["id": id, "input": source.path, "output": directory.path]
            }
            let request = directory.appendingPathComponent("request.json")
            try JSONSerialization.data(withJSONObject: [
                "settings": ["kindlegenPath": tool.path, "maxConcurrency": 1, "authorName": "Test", "readingDirection": "rtl"],
                "jobs": jobs
            ] as [String: Any]).write(to: request)

            let executable = try #require(Bundle.main.url(forAuxiliaryExecutable: "me2press-cli"))
            let cli = Process()
            cli.executableURL = executable
            cli.arguments = ["comic", "--request", request.path]
            cli.standardError = FileHandle.nullDevice
            let stdout = Pipe()
            cli.standardOutput = stdout
            try await cli.runCancellable()
            #expect(cli.terminationStatus == 130)
            let pidText = try String(contentsOfFile: tool.path + ".pid", encoding: .utf8)
            let pid = try #require(pid_t(pidText.trimmingCharacters(in: .whitespacesAndNewlines)))
            #expect(kill(pid, 0) == -1 && errno == ESRCH)

            let data = try #require(try stdout.fileHandleForReading.readToEnd())
            let events = try data.split(separator: 10).map { line in
                try #require(try JSONSerialization.jsonObject(with: Data(line)) as? [String: Any])
            }
            let starts = events.filter { $0["event"] as? String == "job_started" }
            #expect(starts.compactMap { $0["id"] as? String } == ["running"])
            #expect(events.filter { $0["event"] as? String == "summary" }.count == 1)
            let results = try #require(events.last?["results"] as? [[String: Any]])
            #expect(results.compactMap { $0["id"] as? String } == ids)
            #expect(results.compactMap { $0["status"] as? String } == ["cancelled", "cancelled"])
            let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(!files.contains { $0.hasPrefix(".me2press_tmp_") || $0.hasSuffix(".mobi") })
        }
    }
}
