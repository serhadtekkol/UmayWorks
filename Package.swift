// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SerTerm",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SerTerm", targets: ["SerTerm"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0")
    ],
    targets: [
        .executableTarget(
            name: "SerTerm",
            dependencies: [
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ]
        )
    ]
)
