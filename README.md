# SwitchDrop

A native macOS app for sending games, updates and DLC to Sphaira over USB. Built with SwiftUI and libusb for macOS 26 or later. This is a local development build.

## Install from a Mac

1. Quit Sphaira Connect and other USB clients. Open Sphaira on the Switch and select **Y → Menus → Install → USB**. If the last session still shows **Finished**, press **B** and reopen the USB tab.
2. Connect a USB data cable. **USB connected** means the expected interface is present. SwitchDrop waits for your confirmation before claiming it and checking for Sphaira’s greeting.
3. Drop NSP, NSZ, XCI or XCZ files or folders into SwitchDrop, or use **⌘O**. Folders are searched recursively. Review the list and use Delete to remove selected rows. Removing rows leaves your files and installed titles untouched.
4. If you have paired Switch Control, confirm the paired console is also the USB console. **Remove Matches** omits queued files whose filename ID and version match the inventory. No matches are removed automatically.
5. Click **Install…** and confirm. Keep Sphaira open until the session ends. Check **Installed** and **Failed** on the Switch. **⌘.** cancels a transfer. Cancelling leaves completed installations in place.

## Understanding results

- **On Switch** indicates an exact filename ID and version match before a transfer. **Already present** means the same match existed before and after the batch. **Verified** means the paired inventory contains that ID and version after the session. This comparison cannot prove which USB console received a file, that its contents match its name, or that a title is licensed or playable.
- **Sent** means Sphaira received all expected ranges but installation is unconfirmed. PFS0 packages count the header and declared payloads. Padding between them is excluded. Repeated reads count once. XCI and XCZ use the entire image as a conservative reference.
- **ID mismatch** means a single ID in the package directory differs from the filename. Hover over the row to compare IDs. SwitchDrop leaves it out of verified counts and **Remove Matches**, even if the other ID appears on the Switch. Confirm the intended edition before installing.
- **Seen before** means the version matched before transfer but the latest check was inconclusive. **Unverified** means the Switch read only part of the package and no current match could be confirmed. **Not requested** means Sphaira never opened the file. **Check on Switch** means no exact inventory match was found after the transfer. Check Sphaira for the actual result.
- **Interrupted** indicates that an opened file never received a close request. Review the console before re-adding files. SwitchDrop never automatically resends a batch.

## Automatic Wi-Fi checks

With an existing local Switch Control profile at `~/.config/switch-control/identity-free/config.json`, SwitchDrop reads the paired device’s USB status, titles and DLC over HTTPS. The configured local hostname and pinned certificate identify the console. The app reads the existing token file and keeps the inventory in memory. It never writes to the Switch Control API.

SwitchDrop checks the paired console automatically when you add packages and after a transfer. Choose **More → Check Inventory** to refresh the results manually. USB transfers still work when the console is unpaired or Wi-Fi is unavailable.

The filename must contain one pair such as `[0100000011D90800][v393216]`. The app checks numeric base, patch and complete DLC records. An incomplete list of games can still provide exact matches. SwitchDrop checks SD card and internal DLC independently and accepts each storage only after all pages agree. A missing entry in an incomplete list is inconclusive. For discovery, keep both devices on the same local network and allow SwitchDrop local network access in macOS if prompted.

## Build and test

Install Xcode with the macOS 26 SDK or later, Homebrew and libusb. The build script copies the dynamic library and its license into the app and applies a local ad hoc signature.

```sh
brew install libusb
./build.sh
open .build/SwitchDrop.app
swift test
```

Set `LIBUSB_PREFIX="$(brew --prefix libusb)"` for direct SwiftPM builds outside the default Apple silicon Homebrew path. To run the optional read-only test with an existing paired Switch, use `SWITCHDROP_CHECK="/path/to/packages" swift test`. This probes USB descriptors, reads file tables and queries the inventory. Protocol tests use a simulated Switch. No test sends packages to hardware.

The USB implementation follows [Sphaira](https://github.com/NaGaa95/sphaira/tree/1.1.6). [libusb](https://libusb.info/) is dynamically linked under LGPL 2.1 or later. The source and rebuild instructions here allow a compatible replacement library.
