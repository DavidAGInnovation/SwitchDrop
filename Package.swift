// swift-tools-version: 6.0
import PackageDescription
import Foundation

let brew = ProcessInfo.processInfo.environment["LIBUSB_PREFIX"] ?? "/opt/homebrew/opt/libusb"
let openssl = ProcessInfo.processInfo.environment["OPENSSL_PREFIX"] ?? "/opt/homebrew/opt/openssl@3"
let package = Package(
    name: "SwitchDrop", platforms: [.macOS("26.0")],
    targets: [
        .target(name: "CLink", cSettings: [.unsafeFlags(["-I" + brew + "/include", "-I" + openssl + "/include"])],
                linkerSettings: [.unsafeFlags(["-L" + brew + "/lib", "-Xlinker", openssl + "/lib/libcrypto.a"]),
                                 .linkedLibrary("usb-1.0")]),
        .executableTarget(name: "SwitchDrop", dependencies: ["CLink"],
                          resources: [.copy("Catalog")]),
        .testTarget(name: "SwitchDropTests", dependencies: ["SwitchDrop"])
    ], swiftLanguageModes: [.v5])
