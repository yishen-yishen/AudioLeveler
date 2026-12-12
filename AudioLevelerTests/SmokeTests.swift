import XCTest
final class SmokeTests: XCTestCase {
    func testDSPVersion() {
        XCTAssertEqual(al_version(), 3)
    }
}
