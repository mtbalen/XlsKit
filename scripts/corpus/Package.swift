// swift-tools-version: 6.1
// The dump tool for the corpus run: XlsKit, from this repository, over one workbook, as JSON.
import PackageDescription
let package = Package(
    name: "dump",
    platforms: [.macOS(.v13)],
    dependencies: [.package(path: "../..")],
    targets: [.executableTarget(name: "dump", dependencies: [.product(name: "XlsKit", package: "XlsKit")])]
)
