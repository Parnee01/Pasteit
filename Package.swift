// swift-tools-version:5.9
import Foundation
import PackageDescription

// Tests on Command Line Tools (no Xcode): run with
//   swift test -Xswiftc -F -Xswiftc /Library/Developer/CommandLineTools/Library/Developer/Frameworks
// The rpaths let the test bundle load Swift Testing. ponytail: CLT-only; drop them on a full Xcode toolchain.
let clt = "/Library/Developer/CommandLineTools/Library/Developer"
// Info.plist is linked into the bare binary too, so `swift test` and the app share one bundle ID (and settings).
let infoPlist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Sources/Pasteit/Info.plist").path
let package = Package(
    name: "Pasteit",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Pasteit", exclude: ["Info.plist", "AppIcon.icns"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", infoPlist])]),
        .testTarget(name: "PasteitTests", dependencies: ["Pasteit"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "\(clt)/Frameworks",
                                           "-Xlinker", "-rpath", "-Xlinker", "\(clt)/usr/lib"])]),
    ]
)
