import Foundation
import XCTest
@testable import RecallCore

final class NDJSONLineStreamTests: XCTestCase {
    func testDrainsRecordsLargerThanPipeCapacityInAggregate() async {
        let pipe = Pipe()
        let stream = NDJSONLineStream(handle: pipe.fileHandleForReading)
        let payload = String(repeating: "x", count: 42_000)

        let writer = Task.detached {
            for index in 0..<3 {
                let line = "{\"index\":\(index),\"payload\":\"\(payload)\"}\n"
                try? pipe.fileHandleForWriting.write(contentsOf: Data(line.utf8))
            }
            try? pipe.fileHandleForWriting.close()
        }

        var records: [String] = []
        for await line in stream.lines {
            records.append(line)
        }
        await writer.value

        XCTAssertEqual(records.count, 3)
        XCTAssertTrue(records.allSatisfy { $0.count > 42_000 })
    }

    func testProcessTerminationForcesStreamCompletion() async throws {
        let pipe = Pipe()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/printf")
        process.arguments = ["{\"type\":\"done\"}\\n"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let stream = NDJSONLineStream(handle: pipe.fileHandleForReading)
        process.terminationHandler = { [stream] _ in stream.drainAndFinish() }

        try process.run()
        var records: [String] = []
        for await line in stream.lines { records.append(line) }
        process.waitUntilExit()

        XCTAssertEqual(process.terminationStatus, 0)
        XCTAssertEqual(records, [#"{"type":"done"}"#])
    }
}
