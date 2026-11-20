import XCTest


final class TankStatusTests: XCTestCase {
    private func note(alive: Int, hunters: Int, gen: Int) -> TankStatus {
        TankStatus(alive: alive, generation: gen, born: 0, savedAt: 0, hunters: hunters)
    }

    func testEvents() {
        let before = note(alive: 8, hunters: 0, gen: 10)
        XCTAssertNil(TankStatus.newEvent(previous: nil, alive: 8, hunters: 0, generation: 10))
        XCTAssertNil(TankStatus.newEvent(previous: before, alive: 8, hunters: 0, generation: 11))
        XCTAssertEqual(TankStatus.newEvent(previous: before, alive: 8, hunters: 1, generation: 10), "A hunter appeared")
        XCTAssertEqual(TankStatus.newEvent(previous: before, alive: 3, hunters: 0, generation: 10), "Down to 3 swimmers")
        XCTAssertEqual(TankStatus.newEvent(previous: note(alive: 8, hunters: 2, gen: 10), alive: 8, hunters: 0, generation: 10), "The hunters are gone")
        XCTAssertEqual(TankStatus.newEvent(previous: before, alive: 8, hunters: 0, generation: 15), "Generation 15 reached")
    }
}
