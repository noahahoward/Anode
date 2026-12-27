import XCTest
@testable import PowerKit

final class DockMinimizedThumbnailTests: XCTestCase {
    /// The measured tile: 73 pt, with a 586 x 488 window.
    func testMatchesTheRealDocksMinimizedTile() {
        let icon = CGRect(x: 0, y: 0, width: 73, height: 73)
        let l = DockMinimizedThumbnail.layout(in: icon, pictureSize: CGSize(width: 586, height: 488))
        XCTAssertEqual(l.picture.width, 68.6, accuracy: 0.6)
        XCTAssertEqual(l.picture.height, 57.1, accuracy: 0.6)
        XCTAssertEqual(l.picture.midX, icon.midX, accuracy: 0.01)
        XCTAssertEqual(l.picture.midY, icon.midY, accuracy: 0.01)
        XCTAssertEqual(l.badge.width, 22, accuracy: 0.5)
        XCTAssertEqual(l.picture.maxX - l.badge.maxX, 1.5, accuracy: 0.3)
        XCTAssertEqual(l.picture.minY - l.badge.minY, 3.4, accuracy: 0.3, "the badge hangs below the picture")
    }

    func testATallWindowFitsTheSameBox() {
        let icon = CGRect(x: 10, y: 20, width: 80, height: 80)
        let l = DockMinimizedThumbnail.layout(in: icon, pictureSize: CGSize(width: 300, height: 600))
        XCTAssertEqual(l.picture.height, 80 * DockMinimizedThumbnail.boxShare, accuracy: 0.01)
        XCTAssertEqual(l.picture.width, l.picture.height / 2, accuracy: 0.01)
        XCTAssertTrue(icon.insetBy(dx: -5, dy: -5).contains(l.picture))
    }

    func testAnEmptyPictureHasNoSize() {
        let l = DockMinimizedThumbnail.layout(in: CGRect(x: 0, y: 0, width: 70, height: 70), pictureSize: .zero)
        XCTAssertEqual(l.picture.size, .zero)
    }
}
