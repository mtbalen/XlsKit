// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "XlsKit",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "XlsKit", targets: ["XlsKit"]),
    ],
    targets: [
        .target(name: "XlsKit"),
        .testTarget(name: "XlsKitTests", dependencies: ["XlsKit"], resources: [.copy("Fixtures")]),
    ]
)
