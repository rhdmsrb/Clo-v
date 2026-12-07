import XCTest
import UIKit
@testable import CLOV

/// A picked photo is shrunk and turned upright before the Create wizard keeps it.
final class PickedPhotoPreparationTests: XCTestCase {
    private func photo(width: CGFloat, height: CGFloat, orientation: UIImage.Orientation) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let base = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        guard let cgImage = base.cgImage else { fatalError("Test image has no bitmap") }
        return UIImage(cgImage: cgImage, scale: 1, orientation: orientation)
    }

    private func pixelSize(_ image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    func testLargeSidewaysPhotoIsShrunkToTheLimitAndTurnedUpright() async {
        let picked = photo(width: 4032, height: 3024, orientation: .right)

        let prepared = await PhotoSlotView.prepared(picked)

        XCTAssertEqual(prepared.imageOrientation, .up)
        let size = pixelSize(prepared)
        XCTAssertEqual(max(size.width, size.height), PhotoSlotView.pickedMaxDimension, accuracy: 1)
        XCTAssertGreaterThan(size.height, size.width, "A .right photo is portrait once upright")
    }

    func testSmallSidewaysPhotoKeepsItsSizeButIsTurnedUpright() async {
        let picked = photo(width: 800, height: 600, orientation: .right)

        let prepared = await PhotoSlotView.prepared(picked)

        XCTAssertEqual(prepared.imageOrientation, .up)
        XCTAssertEqual(pixelSize(prepared), CGSize(width: 600, height: 800))
    }

    func testSmallUprightPhotoIsReturnedUnchanged() async {
        let picked = photo(width: 800, height: 600, orientation: .up)

        let prepared = await PhotoSlotView.prepared(picked)

        XCTAssertTrue(prepared === picked)
    }
}
