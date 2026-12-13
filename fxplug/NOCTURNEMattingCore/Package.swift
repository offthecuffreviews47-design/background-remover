// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "NOCTURNEMattingCore",
    platforms: [.macOS(.v13)],
    products: [.library(name: "NOCTURNEMattingCore", targets: ["NOCTURNEMattingCore"])],
    targets: [
        .target(name: "NOCTURNEMattingCore"),
        .testTarget(name: "NOCTURNEMattingCoreTests", dependencies: ["NOCTURNEMattingCore"])
    ]
)
