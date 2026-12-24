// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "WhatNextCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "WhatNextCore", targets: ["WhatNextCore"])],
    targets: [
        // Apple platforms ship SQLite as a module; Linux, where the tests also run, needs this one.
        .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "WhatNextCore", dependencies: [.target(name: "CSQLite", condition: .when(platforms: [.linux]))]),
        .testTarget(name: "WhatNextCoreTests", dependencies: ["WhatNextCore"]),
    ]
)
