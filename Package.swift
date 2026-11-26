// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PPCStudio",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "PPCStudio", dependencies: ["VMac"], path: "App/Sources"),
        // Mini vMac as a Macintosh 128K, gathered by vmac/build-vmac.sh.
        .target(
            name: "VMac",
            path: "vmac/core",
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-w", "-O2"])]
        ),
    ]
)
