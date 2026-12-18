// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "AnnexBar",
    platforms: [.macOS(.v13)],
    targets: [.executableTarget(name: "AnnexBar", path: "Sources/AnnexBar")]
)
