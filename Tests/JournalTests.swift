import XCTest

final class JournalTests: XCTestCase {
    func testWrappedLinesJoinAndBlocksSplit() {
        let text = """
        # Signals

        ## The goal

        A world that keeps
        inventing.

        - **It isn't a phone app first.** It runs
          on the Mac.
        - A journal.
        """
        XCTAssertEqual(Journal.blocks(from: text), [
            .title("Signals"),
            .heading("The goal"),
            .paragraph("A world that keeps inventing."),
            .item("**It isn't a phone app first.** It runs on the Mac."),
            .item("A journal."),
        ])
    }

    func testTheRealJournalParses() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SIGNALS.md")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { throw XCTSkip("SIGNALS.md is on the signals branch") }
        let blocks = Journal.blocks(from: text)
        XCTAssertEqual(blocks.first, .title("Signals"))
        XCTAssertTrue(blocks.contains(.heading("Journal")))
    }
}
