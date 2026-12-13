import CoreImage
import XCTest
@testable import NOCTURNEMattingCore

final class NOCTURNEMattingEngineTests: XCTestCase {
    func testFitStretchMatchesTargetExtent() {
        let input = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        let target = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let result = NOCTURNEMattingEngine.fit(input, to: target, mode: .stretch)
        XCTAssertEqual(result.extent.integral, target.integral)
    }

    func testFitCoverCropsToTargetExtent() {
        let input = CIImage(color: .blue).cropped(to: CGRect(x: 0, y: 0, width: 640, height: 480))
        let target = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        let result = NOCTURNEMattingEngine.fit(input, to: target, mode: .cover)
        XCTAssertEqual(result.extent.integral, target.integral)
    }

    func testTransparentModePreservesSourceExtent() {
        let engine = NOCTURNEMattingEngine()
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        let mask = CIImage(color: .white).cropped(to: source.extent)
        let result = engine.composite(source: source, mask: mask, mode: .transparent)
        XCTAssertEqual(result.extent.integral, source.extent.integral)
    }

    func testOriginalModeReturnsSourceExtent() {
        let engine = NOCTURNEMattingEngine()
        let source = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1280, height: 720))
        let mask = CIImage(color: .white).cropped(to: source.extent)
        let result = engine.composite(source: source, mask: mask, mode: .original)
        XCTAssertEqual(result.extent.integral, source.extent.integral)
    }
}
