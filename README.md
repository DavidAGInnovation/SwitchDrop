# SwitchDrop

Send games, updates and DLC from your Mac to Sphaira over USB. With Switch Control paired over Wi-Fi, you can confirm a mixed batch once and let SwitchDrop check the game edition before sending DLC.

**[Download SwitchDrop.dmg](https://github.com/DavidAGInnovation/SwitchDrop/releases/latest/download/SwitchDrop.dmg)** · [Release notes](https://github.com/DavidAGInnovation/SwitchDrop/releases/latest) · [SHA-256 checksum](https://github.com/DavidAGInnovation/SwitchDrop/releases/latest/download/SwitchDrop.dmg.sha256)

Requires an **Apple silicon Mac** running **macOS 26 or later**. The download includes libusb. You only need Homebrew and Xcode if you build from source.

<p align="center">
  <img src="docs/images/switchdrop.png" width="740" alt="SwitchDrop on macOS with a Switch connected over USB and a drop area for packages or folders">
</p>

## Install SwitchDrop on your Mac

1. Download **SwitchDrop.dmg** above. If you’re updating, finish any transfers and quit SwitchDrop.
2. Open the disk image and drag **SwitchDrop** into **Applications**. If your previous copy is in your personal Applications folder, replace it there to avoid keeping two copies.
3. Eject the disk image and open **SwitchDrop** from Applications. If you use Switch Control, allow local network access when prompted.

**First launch on macOS.** Version 0.3.0 was signed with a Developer ID certificate. Apple has not notarized this release, so macOS may block the disk image or app. Check the download against the release checksum and review [Apple’s guidance for opening downloaded apps](https://support.apple.com/en-us/102445). If you trust the verified download, use **System Settings → Privacy & Security → Open Anyway** after the blocked attempt. Stop if macOS reports damage or malware, or if the checksum differs.

To check the download, save the DMG and its checksum in Downloads with their original filenames and run this in Terminal.

```sh
cd ~/Downloads
shasum -a 256 -c SwitchDrop.dmg.sha256
```

The expected result is `SwitchDrop.dmg: OK`.

## Content Catalog

Open **SwitchDrop → Content Catalog…** or **More (…) → Content Catalog…**. You can check the paired Switch over Wi-Fi even with an empty queue and no USB connection. Opening the catalog reads the inventory. **Check Now** also refreshes public metadata. No packages are downloaded or installed by these checks.

- **Games** compares the highest installed base or patch revision with the highest known revision for the exact edition.
- **Updates** shows games and DLC with newer known versions and flags older queued revisions. **DLC** includes installed and queued add-ons plus related store titles. Offline identification records alone never count as missing DLC. Search by game, DLC name or title ID.
- **Installed** comes from Switch Control. **Known** is the highest revision observed in the available sources. **Queued** shows the highest queued revision when available. Queued versions can come from filenames. They never raise the known version. Hover over a title for the sources and individual queued versions.
- **Up to date** means the installed revision matches the best available record. **Newer than records** means the installed version is ahead of the public sources. **Matched locally** means a queued file with valid header signatures has matching metadata and registered content IDs for that installed revision. None of these guarantees Nintendo has no newer release.
- **Missing DLC** means a queued or store-listed title was absent from both complete storage scans. It says nothing about purchase history. Unreadable inventories, incomplete registrations and missing version evidence can yield **Unverified**. An offline catalog never substitutes for live installation checks.

### Sources and privacy

Open **Sources** to review timestamps, counts, unavailable feeds and automatic checks. SwitchDrop refreshes bulk metadata on launch when due and every 24 hours while open. Game-specific lookups run when you open the catalog with a paired Switch or queued titles. You can turn off automatic checks and refresh manually.

| Source | Used for |
| --- | --- |
| [TitleDB](https://github.com/blawar/titledb) | Version histories and offline DLC identification by metadata and payload IDs |
| [Ghost Land](https://data.ghostland.at/nx/owned.txt) and [nx-versions](https://github.com/16BitWonder/nx-versions) | Public title ID and revision lists |
| [scene.cat](https://scene.cat/?cat=nsw) | Recent update release notes. SwitchDrop reads the recent feed, requests matching release numbers and checks the exact patch ID. |
| [Nintendo eShop US](https://www.nintendo.com/us/store/) | Optional game and DLC names and relationships, including bundle members. Regional availability varies. |
| Switch Control and selected files | Local inventory, exact edition checks and signed metadata matches |

**Include Nintendo eShop (US)** is off by default. Enabling it sends the relevant base game IDs and related store product IDs to Nintendo using an anonymous storefront session. Turning it off stops future lookups and retains cached names. The public feeds receive no console credentials, inventory lists, package files or hashes. Requests for individual release notes can reveal interest in a game.

SwitchDrop keeps public version lists and requested storefront metadata in `~/Library/Application Support/SwitchDrop/Content-v1.cache`. It checks the SHA-256 checksum on load, saves atomically and keeps the previous data for failed sources. Cached storefront results may reveal which games were checked. Live installed versions, pairing data and package paths are excluded from this file. Public sources can lag, differ or omit titles.

## Automatic TitleDB updates

SwitchDrop 0.2.0 and later can update the offline DLC catalog without reinstalling the app. **Automatic checks are on by default.** SwitchDrop checks GitHub when you open the window if a check is due, then once every 24 hours while it stays open.

- Open **SwitchDrop → Content Catalog…** or **More (…) → Content Catalog…** and click **Sources** to see the loaded record count, TitleDB revision and last successful check. Click **Check Now** for a manual refresh. Turn off automatic checks here to use only manual updates.
- If the two metadata files are unchanged, SwitchDrop skips the large downloads. When either changes, SwitchDrop downloads both from the same revision and rebuilds the catalog locally. The current inputs total about 138 MB before compression. No filenames, package hashes, inventory or pairing details go to GitHub.
- An open queue keeps its original catalog through all imports and transfers. To use a new catalog for those files, finish the transfer, clear the list and add them again.
- If an update fails, the previous catalog remains available. Check the message in **Content Catalog…** for details. The app can still identify supported DLC offline. Installed game checks still require the paired Switch over Wi-Fi.

This updater only downloads metadata. Use the [latest DMG](https://github.com/DavidAGInnovation/SwitchDrop/releases/latest/download/SwitchDrop.dmg) to update the app itself.

## Install from a Mac

1. Quit other USB transfer apps. Open Sphaira on the Switch and select **Y → Menus → Install → USB**. If the last session still shows **Finished**, press **B** and reopen the USB tab.
2. Connect a USB data cable. **USB connected** means the expected interface is present. SwitchDrop waits for your confirmation before claiming it and checking for Sphaira’s greeting.
3. Drop NSP, NSZ, XCI or XCZ files or folders into SwitchDrop, or use **⌘O**. Folders are searched recursively. Review the list and use Delete to remove selected rows. Removing rows leaves your files and installed titles untouched.
4. If you have paired Switch Control, confirm the paired console is also the USB console. **Remove Matches** omits queued files whose ID and version match the inventory. No matches are removed automatically.
5. Click **Install…** and confirm once for the whole batch, including DLC marked **After game**. Keep Sphaira’s USB tab open and Wi-Fi connected until the session ends. Check **Installed** and **Failed** on the Switch. **⌘.** cancels a transfer. Cancelling leaves completed installations in place.

## Archive signature checks

Starting with **0.2.1**, SwitchDrop can check Nintendo’s signatures on the metadata and content archive headers in NSP and NSZ files. Hover over the package name or status for the result.

Starting with **0.2.2**, a signature failure is a warning rather than a reason to block installation.

SwitchDrop uses the local `header_key` entry in `~/.config/eshop-version/common.keys` when you add files. The check runs on your Mac. SwitchDrop ships only the public verification keys. It never saves or uploads your header key. If the file is absent, the tooltip says signatures were not checked and the usual ID and edition checks still apply. After changing your configuration, remove the packages from the queue and add them again.

- **Authenticity failed** means a Nintendo signature did not match the archive header. The orange warning and tooltip name the affected archive and say whether it contains metadata or content. The warning remains visible during other status changes. It does not prevent installation by itself.
- **Can’t check signature** means the configured key file or an archive header could not be read, or the signature generation is unsupported. This is also a warning. Hover for the specific reason.

Signature warnings do not override the DLC ID, edition and base game checks. Those checks can still block a package. A signature warning alone allows the package into the usual confirmation and USB transfer. Sphaira may still reject it, so check **Installed** and **Failed** on the Switch.

SwitchDrop checks the fixed-key RSA-PSS signature on each NCA header, including the header retained in compressed NCZ entries. It rechecks the header bytes before sending a file. A passing signature authenticates the signed header only. It cannot establish the integrity of every payload byte, ticket validity or ownership. XCI and XCZ images are outside this check.

## DLC edition checks

SwitchDrop automatically checks DLC against the installed base games on the paired Switch. It reads title IDs from `.tik` and `.cert` entries in NSP and NSZ packages, compares them with IDs in the filename and checks the exact parent game ID. A game with the same name but a different ID does not qualify. Only an installed base game confirmed by Switch Control counts.

### Add a game, update and DLC together

Drop all three into the queue in any order. If the paired Switch has a complete game list and the matching base game is queued but missing, its DLC shows **After game**. The confirmation includes these packages and shows how many will wait. Check that the paired Switch is the one connected by USB.

<p align="center">
  <img src="docs/images/queue.png" width="740" alt="Sample queue with Cloud Harbor and its update marked Queued and three DLC packages marked After game">
  <br>
  <em>Sample queue with a fictional game, an update and three DLC packages.</em>
</p>

1. Click **Install…** and confirm once. SwitchDrop sends one file list to Sphaira. Recognizable games come first, followed by updates, DLC for installed games and finally the waiting DLC.
2. When Sphaira asks to open the first waiting DLC, SwitchDrop checks that Sphaira has closed the earlier packages. It then reads a fresh game list over Wi-Fi from the same paired console.
3. SwitchDrop automatically sends waiting DLC only for exact base game IDs in that list. Leave the USB tab open. You don’t need to approve a second batch. Check **Installed** and **Failed** in Sphaira when it finishes.

A queued game ID determines the order. Only the installed game list can release DLC. An update alone cannot qualify, and a game with the same name from another edition won’t match. Check the update result separately if the DLC requires a newer version.

**If verification stops**, unopened waiting DLC stays in the queue. SwitchDrop stops if the required game is absent, the fresh list is incomplete, the connection fails or the check exceeds two seconds. This leaves time to reply within Sphaira’s three-second USB timeout. Check the console and choose **More → Check Inventory**. If needed, reopen the USB tab and start a new batch for the remaining files. SwitchDrop never automatically resends a batch.

### Reading a DLC ID from the package

Starting with **0.2.3**, SwitchDrop reads the declared DLC ID from the [metadata archive header](https://switchbrew.org/wiki/NCA_Format) inside an NSP or NSZ. This works offline with the same local configuration used for [signature checks](#archive-signature-checks). It works even when the filename contains no ID, TitleDB has no record and the DLC has never been installed. Starting with **0.2.4**, a ticketless DLC with validated archive content can use that ID for the exact installed base game check without a catalog entry or prior DLC installation.

Look below the package name to see the source for ticketless DLC.

| Source | What SwitchDrop found |
| --- | --- |
| **CNMT header** | The single `.cnmt.nca` archive declares a DLC ID. Its header does not supply a DLC version, so the caption omits the version. |
| **CNMT · TitleDB** | The offline catalog matches the metadata and payloads to a title ID and version. |
| **CNMT · Switch** | The paired console’s inventory matches the metadata and payloads to one installed title ID and version. |

Hover over the row to see the declared ID and the signature result. The header must identify a metadata archive, match its size and contain a DLC ID. If the header is unreadable or several metadata archives are present, SwitchDrop skips the direct reading.

If the header ID agrees with the package filename and other available records, SwitchDrop can send the DLC when Switch Control confirms its exact base game ID. If the game is queued in the same batch, the DLC waits until the game appears in a fresh installed game list. Conflicting IDs, damaged content or a missing base game still prevent transfer. **Authenticity failed** remains an orange warning with the specific archive reason in its tooltip; it does not block transfer by itself. A matching ID does not establish authenticity or ownership, and Sphaira can still reject the package.

### Confirming packages without tickets or certificates

SwitchDrop hashes the single `.cnmt.nca` metadata archive and each uncompressed `.nca` payload. The first 16 bytes of every SHA-256 digest must match the archive’s content ID. SwitchDrop looks up the metadata content ID and exact set of payload IDs to confirm the DLC version.

- The [offline TitleDB catalog](#automatic-titledb-updates) works before the first installation. SwitchDrop sends no filenames or hashes to TitleDB. **On Switch** still requires an independent inventory match.
- When the catalog has no entry, the paired lookup requires a Switch Control build that reports content IDs, complete SD and internal storage scans and one consistent registration. Identical copies count once.

An exact base game match is required before transfer, whether the DLC ID comes from the header, TitleDB or the paired inventory. SwitchDrop blocks conflicting IDs or versions. The lookup excludes compressed payloads, extra files, multiple metadata archives and packages with more than 16 payloads. [Archive signature checks](#archive-signature-checks) run independently of this lookup.

### Review blocked packages

The confirmation excludes blocked packages. They stay in the queue. Hover over one to see the reason and the required game ID when available.

- **Older version** means Switch Control reports a newer installed revision of the same patch or DLC. This check depends on the available inventory and identifiable package versions. Public lists alone never block a transfer.
- **Invalid package** means the archives failed validation against a recognized metadata ID. **ID conflict** means the archive header, package directory, catalog or Switch records disagree. Check the original package and edition before proceeding.
- **ID mismatch** means the filename disagrees with the package. Check the original file and edition.
- **No base game** means the installed game list lacks the required edition.
- **Check games** means the paired Switch could not confirm the game. Check Wi-Fi and refresh the inventory.
- **Check IDs** or **DLC ID unclear** means the IDs are ambiguous or SwitchDrop could not read and validate an ID from the package or independent records. Check the package and paired inventory.

When you confirm a batch with DLC, SwitchDrop refreshes the inventory. If the approved package list, waiting game IDs or a CNMT identification changes, it stops before sending any files. Make sure the paired Switch is the one connected by USB. The USB interface does not independently confirm the console’s identity.

The edition check covers identifiable DLC. It cannot detect every mislabelled package or guarantee that a game update is recent enough to use the DLC.

## Understanding results

- **On Switch** indicates an exact ID and version match from the filename or CNMT lookup before a transfer. **Already present** means the same match existed before and after the batch. **Verified** means the paired inventory contains that ID and version after the session. This comparison cannot prove which USB console received a file, that its contents match its name, or that a title is licensed or playable.
- **Sent** means Sphaira received all expected ranges but installation is unconfirmed. PFS0 packages count the header and declared payloads. Padding between them is excluded. Repeated reads count once. XCI and XCZ use the entire image as a conservative reference.
- **Seen before** means the version matched before transfer but the latest check was inconclusive. **Unverified** means the Switch read only part of the package and no current match could be confirmed. **Not requested** means Sphaira never opened the file. **Check on Switch** means no exact inventory match was found after the transfer. Check Sphaira for the actual result.
- **Interrupted** indicates that an opened file never received a close request. Review the console before re-adding files. SwitchDrop never automatically resends a batch.

## Automatic Wi-Fi checks

With an existing local Switch Control profile at `~/.config/switch-control/identity-free/config.json`, SwitchDrop reads the paired device’s USB status, titles and DLC over HTTPS. The configured local hostname and pinned certificate identify the console. The app reads the existing token file and keeps the inventory in memory. It never writes to the Switch Control API.

SwitchDrop checks the paired console when you add packages, before sending a batch with DLC and after a transfer. For **After game** packages it also checks the game list during the transfer. Choose **More → Check Inventory** to refresh the results manually. Games and updates can still transfer offline. Identified DLC stays blocked until its base game is confirmed.

For filename matching, include one pair such as `[0100000011D90800][v393216]`. The app checks numeric base, patch and complete DLC records. An incomplete list of games can still provide exact matches. SwitchDrop checks SD card and internal DLC independently and accepts each storage only after all pages agree. A missing entry in an incomplete list is inconclusive. For discovery, keep both devices on the same local network and allow SwitchDrop local network access in macOS if prompted.

## Catalog provenance

Version 0.3.0 includes a fallback catalog of 11,323 DLC records from [TitleDB revision `78681d4`](https://github.com/blawar/titledb/tree/78681d452e2002a9911b3ca6b4caddb4e25febcd). [TitleDB](https://github.com/blawar/titledb) is a community-maintained metadata source. See [its MIT license](Sources/SwitchDrop/Catalog/TitleDB-LICENSE.txt).

[The in-app updater](Sources/SwitchDrop/TitleDB.swift) reads the latest commit on TitleDB’s master branch over HTTPS. It checks the license ID, file sizes and Git blob IDs, then uses the same selection rules as the bundled catalog. It rejects older revisions, conflicting mappings and drops of more than 10% in record count. These checks cover consistency and integrity. TitleDB remains a third-party data source.

SwitchDrop stores the validated catalog and revision together in `~/Library/Application Support/SwitchDrop/TitleDB-v1.cache` using an atomic write. It checks the SHA-256 checksum and validates the records on launch. A missing or damaged cache falls back to the bundled snapshot, which has a pinned SHA-256 digest. The paired lookup remains available even if neither catalog loads.

[The generator](Scripts/catalog.py) verifies pinned input digests before joining `cnmts.json` and `ncas.json`. It includes only single-version DLC with a unique metadata archive, an explicit matching parent game and matching payload records. The NCA index lacks a version field, so the generator excludes ambiguous joins. The result contains only IDs and versions.

Run `python3 Scripts/catalog.py --check` to reproduce and compare the snapshot, or add `--source /path/to/inputs` to use local copies of both JSON files and `LICENSE`. Normal builds need no catalog downloads. Before publishing a release, compare the pinned revision with TitleDB’s latest commit. To update the snapshot, review the upstream revision and input hashes, update the generator pins and regenerate. Review the diff, update `CatalogSource.bundled` in `TitleDB.swift` and the digest in `DLCCatalog.swift` and update the count in this README and the catalog test before rebuilding.

## Build and test

Install Xcode with the macOS 26 SDK or later and Homebrew. The build script bundles libusb, statically links OpenSSL’s libcrypto for reading encrypted headers, includes both licenses and applies a local ad hoc signature. macOS Security verifies the signatures. The [v0.3.0 release](https://github.com/DavidAGInnovation/SwitchDrop/releases/tag/v0.3.0) includes the source archive for the bundled libusb 1.0.30.

```sh
brew install libusb openssl@3
./build.sh
open .build/SwitchDrop.app
swift test
```

For a macOS 26 distribution build, use libraries built for macOS 26 or earlier. Set `OPENSSL_PREFIX` to the compatible OpenSSL 3 prefix if your Homebrew installation targets a newer system. Use the same prefix for tests and builds.

The standard tests use simulated catalog responses and temporary storage. To test direct reading with your local configuration, set `SWITCHDROP_SIGNED` to a signed NSP and `SWITCHDROP_BAD_SIGNATURE` to a ticketless DLC NSP with a failed metadata signature and a matching `[title ID][vN]` filename. Run `swift test`. The test disables the catalog, checks a temporary copy with no ID in the filename, checks that a conflicting filename is blocked, and uses a simulated USB peer to confirm the matching base game permits transfer while the orange warning remains. It leaves the original files untouched.

Set `SWITCHDROP_TITLEDB=/path/to/pinned/inputs` to compare the native generator with the bundled digest. Set `SWITCHDROP_LIVE_TITLEDB=1` to test a full download from GitHub without modifying the app’s cache.

Set `LIBUSB_PREFIX="$(brew --prefix libusb)"` for direct SwiftPM builds outside the default Apple silicon Homebrew path. To run the optional read-only test with an existing paired Switch, use `SWITCHDROP_CHECK="/path/to/packages" swift test`. This probes USB descriptors, reads packages and queries the inventory. To assert a CNMT match for a single file, also set `SWITCHDROP_EXPECT_CNMT` to its uppercase 16-digit title ID. The default tests simulate file requests, including a game, update and multiple DLC packages in one session, wrong editions, timeouts and cancellation.

To test the live USB handshake and mid-session game check, open Sphaira’s **USB** tab and wait for the file list. Point the test at one identified DLC whose base game is installed on the paired Switch.

```sh
SWITCHDROP_EMPTY_SESSION=1 SWITCHDROP_CHECK="/path/to/installed-dlc.nsp" swift test
```

The test removes the base game only from its in-memory starting inventory. It simulates file requests while checking the actual game list over Wi-Fi. The real USB session receives an empty file list and ends with zero packages. Reopen the USB tab before the next transfer.

The USB implementation follows [Sphaira](https://github.com/NaGaa95/sphaira/tree/1.1.6). [libusb](https://libusb.info/) is dynamically linked under LGPL 2.1 or later. The source and rebuild instructions here allow a compatible replacement library.

Set `SWITCHDROP_LIVE_CONTENT=1` to test the read-only paired inventory and live public sources, including US storefront lookups for the installed games. Optionally set `SWITCHDROP_LOCAL_DLC` to a matching signed package to check local corroboration. Set `SWITCHDROP_STORE_GAME` to a 16-digit hexadecimal base game ID for a standalone public refresh and offline-cache test. These tests use no USB transfers.
