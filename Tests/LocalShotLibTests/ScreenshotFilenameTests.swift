import XCTest
@testable import LocalShotLib

final class ScreenshotFilenameTests: XCTestCase {
    func testNameIgnoresTheUserRegion() throws {
        let date = try XCTUnwrap(Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2026, month: 3, day: 4, hour: 17, minute: 6, second: 7)))

        for region in ["th_TH", "ja_JP@calendar=japanese", "ar_SA"] {
            // Stands in for the formatter that a Mac in this region hands out.
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: region)
            XCTAssertEqual(
                screenshotFilename(for: date, formatter: formatter),
                "LocalShot 2026-03-04 at 17.06.07.png", region)
        }
    }
}
