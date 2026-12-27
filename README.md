# SwitchDrop

A native macOS app for sending games, updates and DLC to Sphaira over USB. Built with SwiftUI and libusb for macOS 26 or later. This is a local development build.

## Install from a Mac

1. Quit Sphaira Connect and other USB clients. Open Sphaira on the Switch and select **Y → Menus → Install → USB**. If the last session still shows **Finished**, press **B** and reopen the USB tab.
2. Connect a USB data cable. **USB connected** means the expected interface is present. SwitchDrop waits for your confirmation before claiming it and checking for Sphaira’s greeting.
3. Drop NSP, NSZ, XCI or XCZ files or folders into SwitchDrop, or use **⌘O**. Folders are searched recursively. Review the list and use Delete to remove selected rows. Removing rows leaves your files and installed titles untouched.
4. If you have paired Switch Control, confirm the paired console is also the USB console. **Remove Matches** omits queued files whose ID and version match the inventory. No matches are removed automatically.
5. Click **Install…** and confirm. Keep Sphaira open until the session ends. Check **Installed** and **Failed** on the Switch. **⌘.** cancels a transfer. Cancelling leaves completed installations in place.

## DLC edition checks

SwitchDrop automatically checks DLC against the installed base games on the paired Switch. It reads title IDs from `.tik` and `.cert` entries in NSP and NSZ packages, compares them with IDs in the filename and checks the exact parent game ID. A game with the same name but a different ID does not qualify. Only an installed base game confirmed by Switch Control counts.

### Add a game, update and DLC together

Drop all three into the same queue. SwitchDrop lists recognizable base games first in the USB manifest, then updates, then eligible DLC. You can review the queue in its original order.

- **New game.** If the matching game is queued, its DLC shows **After game**. Confirm the game and update first. SwitchDrop keeps the DLC in the queue and checks the paired inventory when the session ends. Check **Installed** and **Failed** in Sphaira. Once the game is confirmed, reopen the USB tab if it says **Finished** and click **Install…** again for the remaining DLC.
- **Game already installed.** The update and compatible DLC can go in the same batch. Use **Remove Matches** first if you want to omit installed versions.
- **Game missing or installation failed.** The DLC stays blocked. Use **More → Check Inventory** after installing the correct edition. An update alone cannot satisfy this check.

A recognizable game ID in the queue is only a scheduling hint. A filename or a completed USB read cannot prove that the game installed. Check the update result separately because a DLC may require a newer game version.

### Packages without tickets or certificates

SwitchDrop hashes the single `.cnmt.nca` metadata archive and each uncompressed `.nca` payload. The first 16 bytes of every SHA-256 digest must match the archive’s content ID. The metadata ID and exact set of payload IDs identify the DLC version even if the package filename contains no title ID.

- **CNMT catalog** identifies a match in the bundled [TitleDB metadata snapshot](https://github.com/blawar/titledb/tree/78681d452e2002a9911b3ca6b4caddb4e25febcd). This works before the first installation. Identification is offline. SwitchDrop sends no filenames or hashes to TitleDB. **On Switch** still requires an independent inventory match.
- **CNMT** identifies a match through the paired Switch when the catalog has no entry. This requires a Switch Control build that reports content IDs, complete SD and internal storage scans and one consistent registration. Identical copies count once.

Both methods require an exact base game match before transfer. SwitchDrop blocks conflicting IDs or versions. A missing catalog entry is inconclusive. The lookup excludes compressed payloads, extra files, multiple metadata archives and packages with more than 16 payloads. SwitchDrop reads no console keys and performs no signature or license check.

### Review blocked packages

The confirmation counts only eligible packages. Blocked rows stay in the queue. Hover over one to see the reason and the required game ID when available.

- **Invalid package** means the archives failed validation against a recognized metadata ID. **ID conflict** means the catalog and Switch disagree. Check the original package and edition before proceeding.
- **ID mismatch** means the filename disagrees with the package. Check the original file and edition.
- **No base game** means the installed game list lacks the required edition.
- **Check games** means the paired Switch could not confirm the game. Check Wi-Fi and refresh the inventory.
- **Check IDs** or **DLC ID unclear** means the IDs are ambiguous or the DLC could not be identified independently of its filename. Check the package and paired inventory.

When you confirm a batch with DLC, SwitchDrop refreshes the inventory. If the eligible list or a CNMT identification changes, it stops before sending any files. Make sure the paired Switch is the one connected by USB. The USB interface does not independently confirm the console’s identity.

This check covers identifiable DLC. It cannot detect every mislabelled package or inspect the contents of XCI/XCZ images. It does not authenticate package contents, check ownership or guarantee that a game update is recent enough to use the DLC.

## Understanding results

- **On Switch** indicates an exact ID and version match from the filename or CNMT lookup before a transfer. **Already present** means the same match existed before and after the batch. **Verified** means the paired inventory contains that ID and version after the session. This comparison cannot prove which USB console received a file, that its contents match its name, or that a title is licensed or playable.
- **Sent** means Sphaira received all expected ranges but installation is unconfirmed. PFS0 packages count the header and declared payloads. Padding between them is excluded. Repeated reads count once. XCI and XCZ use the entire image as a conservative reference.
- **Seen before** means the version matched before transfer but the latest check was inconclusive. **Unverified** means the Switch read only part of the package and no current match could be confirmed. **Not requested** means Sphaira never opened the file. **Check on Switch** means no exact inventory match was found after the transfer. Check Sphaira for the actual result.
- **Interrupted** indicates that an opened file never received a close request. Review the console before re-adding files. SwitchDrop never automatically resends a batch.

## Automatic Wi-Fi checks

With an existing local Switch Control profile at `~/.config/switch-control/identity-free/config.json`, SwitchDrop reads the paired device’s USB status, titles and DLC over HTTPS. The configured local hostname and pinned certificate identify the console. The app reads the existing token file and keeps the inventory in memory. It never writes to the Switch Control API.

SwitchDrop checks the paired console automatically when you add packages and after a transfer. Choose **More → Check Inventory** to refresh the results manually. Games and updates can still transfer offline. Identified DLC stays blocked until its base game is confirmed.

For filename matching, include one pair such as `[0100000011D90800][v393216]`. The app checks numeric base, patch and complete DLC records. An incomplete list of games can still provide exact matches. SwitchDrop checks SD card and internal DLC independently and accepts each storage only after all pages agree. A missing entry in an incomplete list is inconclusive. For discovery, keep both devices on the same local network and allow SwitchDrop local network access in macOS if prompted.

## Catalog provenance

The app ships with 11,323 DLC records from [TitleDB](https://github.com/blawar/titledb), a community-maintained metadata source. See [its MIT license](Sources/SwitchDrop/Catalog/TitleDB-LICENSE.txt). The catalog covers a subset of releases. SwitchDrop checks the bundled file’s SHA-256 before use. If it is unavailable or damaged, the paired lookup remains available. SwitchDrop Help displays the loaded count.

[The generator](Scripts/catalog.py) verifies pinned input digests before joining `cnmts.json` and `ncas.json`. It includes only single-version DLC with a unique metadata archive, an explicit matching parent game and matching payload records. The NCA index lacks a version field, so the generator excludes ambiguous joins. The result contains only IDs and versions.

Run `python3 Scripts/catalog.py --check` to reproduce and compare the snapshot, or add `--source /path/to/inputs` to use local copies of both JSON files and `LICENSE`. Normal builds need no catalog downloads. To update the snapshot, review the upstream revision and input hashes, update the generator pins and regenerate. Review the diff, update the digest in `DLCCatalog.swift` and update the count in this README and the catalog test before rebuilding.

## Build and test

Install Xcode with the macOS 26 SDK or later, Homebrew and libusb. The build script copies the dynamic library and its license into the app and applies a local ad hoc signature.

```sh
brew install libusb
./build.sh
open .build/SwitchDrop.app
swift test
```

Set `LIBUSB_PREFIX="$(brew --prefix libusb)"` for direct SwiftPM builds outside the default Apple silicon Homebrew path. To run the optional read-only test with an existing paired Switch, use `SWITCHDROP_CHECK="/path/to/packages" swift test`. This probes USB descriptors, reads packages and queries the inventory. To assert a CNMT match for a single file, also set `SWITCHDROP_EXPECT_CNMT` to its uppercase 16-digit title ID. Tests simulate a first-time catalog match, conflicting metadata and staged game, update and DLC batches. Protocol tests use a simulated Switch. No test sends packages to hardware.

The USB implementation follows [Sphaira](https://github.com/NaGaa95/sphaira/tree/1.1.6). [libusb](https://libusb.info/) is dynamically linked under LGPL 2.1 or later. The source and rebuild instructions here allow a compatible replacement library.
