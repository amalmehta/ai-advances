#if os(iOS)
import XCTest
@testable import AI_Advances

/// The iPhone app reads Epoch's zip itself (iOS can't run /usr/bin/unzip).
final class UnzipTests: XCTestCase {
    func testExtractsBundledBenchmarkArchiveLikeUnzip() throws {
        let zip = try XCTUnwrap(Bundle.main.url(forResource: "benchmark_data", withExtension: "zip"))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("unzip-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try Unzip.extract(zip, to: dir)
        // 89 files, four of them in a subfolder, as `unzip -l` lists them.
        let files = (FileManager.default.enumerator(atPath: dir.path)?.allObjects as? [String] ?? [])
            .filter { !$0.hasSuffix("epoch_capabilities_index") }
        XCTAssertEqual(files.count, 89)
        XCTAssertTrue(files.contains("epoch_capabilities_index/eci_scores.csv"))
        XCTAssertTrue(files.contains("benchmark_metadata.csv"))
        let readme = try String(contentsOf: dir.appendingPathComponent("README.md"), encoding: .utf8)
        XCTAssertEqual(readme.utf8.count, 582)
        // And the parser accepts what came out.
        let parsed = try EpochParser.benchmarks(in: dir)
        XCTAssertFalse(parsed.results.isEmpty)
    }

    func testRejectsSomethingThatIsNotAZip() throws {
        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("not-a-zip-\(UUID().uuidString).zip")
        try Data("hello".utf8).write(to: bad)
        defer { try? FileManager.default.removeItem(at: bad) }
        XCTAssertThrowsError(try Unzip.extract(bad, to: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
    }
}
#endif
