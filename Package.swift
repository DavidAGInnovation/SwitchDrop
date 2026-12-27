// swift-tools-version: 6.0
import PackageDescription
import Foundation

let brew = ProcessInfo.processInfo.environment["LIBUSB_PREFIX"] ?? "/opt/homebrew/opt/libusb"
let package = Package(
    name: "SwitchDrop", platforms: [.macOS("26.0")],
    targets: [
        .target(name: "CLink", cSettings: [.unsafeFlags(["-I" + brew + "/include"])],
                linkerSettings: [.unsafeFlags(["-L" + brew + "/lib"]), .linkedLibrary("usb-1.0")]),
        .executableTarget(name: "SwitchDrop", dependencies: ["CLink"],
                          resources: [.copy("Catalog")]),
        .testTarget(name: "SwitchDropTests", dependencies: ["SwitchDrop"])
    ], swiftLanguageModes: [.v5])
