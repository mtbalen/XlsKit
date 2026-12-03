// swift-tools-version: 6.1
// Draws a sheet with XlsLayout, from this repository, as PNG and HTML: the README's picture.
import PackageDescription
let package = Package(
    name: "render",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "../..")],
    targets: [.executableTarget(name: "render", dependencies: [.product(name: "XlsKit", package: "XlsKit")])]
)
