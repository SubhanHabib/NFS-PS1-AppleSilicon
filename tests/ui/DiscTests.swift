import XCTest

final class DiscTests: XCTestCase {
    func testLibraryOffersFolderImport() throws {
        let app=XCUIApplication()
        app.launch()
        let button=app.buttons["Import disc folder"]
        XCTAssertTrue(button.waitForExistence(timeout:30))
        button.tap()
        let snapshot=XCTAttachment(screenshot:XCUIScreen.main.screenshot())
        snapshot.name="System folder picker"
        snapshot.lifetime = .keepAlways
        add(snapshot)
    }
}
