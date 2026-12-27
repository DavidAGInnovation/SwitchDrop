#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export LIBUSB_PREFIX="$(brew --prefix libusb)"
export OPENSSL_PREFIX="${OPENSSL_PREFIX:-$(brew --prefix openssl@3)}"
swift build -c release
bin="$(swift build -c release --show-bin-path)"
bundle=".build/SwitchDrop.app/Contents"
mkdir -p "$bundle"/{MacOS,Frameworks,Resources} .build/SwitchDrop.iconset
swift Resources/Icon.swift .build/SwitchDrop.iconset
iconutil -c icns .build/SwitchDrop.iconset -o "$bundle/Resources/SwitchDrop.icns"
mkdir -p "$bundle/Resources/Catalog"
cp Sources/SwitchDrop/Catalog/{DLC.tsv,TitleDB-LICENSE.txt} "$bundle/Resources/Catalog/"
cp Resources/Info.plist "$bundle/"
cp "$bin/SwitchDrop" "$bundle/MacOS/"
lib="libusb-1.0.0.dylib"
cp "$LIBUSB_PREFIX/lib/$lib" "$bundle/Frameworks/"
cp "$LIBUSB_PREFIX/COPYING" "$bundle/Resources/libusb-COPYING.txt"
cp "$OPENSSL_PREFIX/LICENSE.txt" "$bundle/Resources/OpenSSL-LICENSE.txt"
chmod u+w "$bundle/Frameworks/$lib" "$bundle/MacOS/SwitchDrop"
old="$(otool -L "$bin/SwitchDrop" | awk '/libusb-1.0.0.dylib/{print $1}')"
test -n "$old"
install_name_tool -change "$old" "@executable_path/../Frameworks/$lib" "$bundle/MacOS/SwitchDrop"
codesign --force --sign - "$bundle/Frameworks/$lib"
codesign --force --sign - .build/SwitchDrop.app
codesign --verify --deep --strict .build/SwitchDrop.app
echo "Built $PWD/.build/SwitchDrop.app"
