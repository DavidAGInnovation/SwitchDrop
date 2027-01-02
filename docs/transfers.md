# Transfers and troubleshooting

[First transfer](../README.md#send-your-first-batch) · [Blocked packages](#blocked-packages) · [Transfer results](#transfer-results) · [Signature warnings](#archive-signature-checks)

## Switch Control setup

Games and updates can transfer over USB alone. SwitchDrop uses an existing Switch Control profile to check installed versions and confirm the exact base game for DLC. The packages travel over USB even when Wi-Fi checks are on.

1. Follow the [Switch Control installation instructions](https://github.com/DavidAGInnovation/switch-control#install) on your Switch.
2. On your Mac, follow the [Switch Control client setup](https://github.com/DavidAGInnovation/switch-control#optional-python-client). Use `~/.config/switch-control/identity-free` as the profile directory. SwitchDrop looks for `~/.config/switch-control/identity-free/config.json`.
3. Keep the two devices on the same local network and allow SwitchDrop local network access when macOS asks. Add a package, then choose **More (…) → Check Inventory** to refresh the comparison.

**Make sure the paired Switch is the one connected by USB.** SwitchDrop identifies the paired console by its local hostname and pinned certificate. The USB connection can’t confirm that identity independently.

SwitchDrop uses the profile’s token file to read USB status, titles and DLC over HTTPS. It keeps the inventory in memory and makes no changes through the Switch Control API. It checks when you add files, before sending identified updates or DLC, during a batch with waiting DLC and after a transfer.

## USB connection

If you see **USB not ready**, connect just one Switch with a USB data cable, quit other USB transfer apps and open **Y → Menus → Install → USB** in Sphaira. Check that you selected **USB** instead of **MTP**. If Switch Control has the USB connection, opening Sphaira releases it.

**USB connected** means SwitchDrop detected the expected USB interface. After you confirm the batch, SwitchDrop opens the connection and checks for Sphaira’s greeting. If Sphaira shows **Finished**, press **B** and reopen the USB tab.

<p align="center">
  <img src="images/switchdrop.png" width="600" alt="SwitchDrop showing USB connected and the drop area for packages or folders">
</p>

## Review the queue

SwitchDrop saves the queue locally in `~/Library/Application Support/SwitchDrop/Queue-v1.plist`. It remembers file paths, file metadata, order and transfer results. The original files stay where you put them. **Clear List** removes the saved queue.

On reopening, SwitchDrop checks the files again. If you see **Check file**, reconnect the original drive and click **Check Files**. Hover over the row for the path and details. If the file changed, remove it and add it again. A transfer that was running when you quit appears as **Interrupted**. Choose **Retry** to restart it. SwitchDrop always asks for confirmation before sending files.

SwitchDrop searches folders recursively. Press **Delete** to remove selected rows or click **Remove Matches** to leave out exact inventory matches. Matches stay in the batch unless you remove them. Removing rows leaves the original files and installed titles untouched.

For filename matching, include one title ID followed by one numeric version, such as `[0100000011D90800][v393216]`. Two- or three-letter region tags can appear between them, as in `[0100ABF008968000][US][v0]`. **On Switch** means the paired inventory already contains that ID and version, identified from the filename or [package metadata](#how-switchdrop-identifies-dlc).

An incomplete game list can still confirm a match. A missing entry in an incomplete list is inconclusive. SwitchDrop checks DLC on the SD card and internal storage separately and accepts each storage location only when all pages agree.

### DLC edition checks

Add the game, update and DLC in any order. If a complete inventory shows the game is missing and its exact ID is in the queue, the DLC shows **After game**. The confirmation includes these packages and shows how many will wait.

1. SwitchDrop checks the inventory again. If the approved list, waiting game IDs or metadata matches change, it stops before sending files so you can review the new queue.
2. Sphaira receives one list with recognized games first, then updates, DLC for installed games and finally the waiting DLC.
3. When Sphaira requests the first waiting DLC, SwitchDrop checks that the earlier packages have closed. It reads a fresh game list over Wi-Fi and sends waiting DLC only for exact base game IDs in that list.

A game with the same name but a different ID won’t qualify. An update alone won’t qualify either. Check the update result separately if the DLC needs a newer game version.

**If verification stops**, unopened waiting DLC stays in the queue. The check stops if the game is missing, the list is incomplete, the connection fails or the check exceeds two seconds, leaving time to respond within Sphaira’s three-second USB timeout. Check the console, choose **More → Check Inventory** and review the remaining files before starting another batch. Reopen Sphaira’s USB tab if needed.

### Blocked packages

Blocked files stay in the queue and are excluded from confirmation. Hover over the row to see the reason and the required game ID when available.

| Status | What to check |
| --- | --- |
| **No base game** | Add or install the matching game edition. Check the exact title ID. |
| **Check games** | SwitchDrop couldn’t confirm the game. Check [pairing](#switch-control-setup), Wi-Fi and local network access, then choose **More → Check Inventory**. |
| **Older version** | The paired Switch already has a newer revision of this update or DLC. Public version lists alone never block a transfer. |
| **ID mismatch** | The filename conflicts with the package. Check the original file and edition. |
| **ID conflict** | The archive header, package directory, catalog or Switch records disagree. Check the package and edition. |
| **Invalid package** | The archives don’t match the catalog entry for the metadata. Check the original package. |
| **Check IDs** | The package lists several IDs including DLC. Use separate files. |
| **DLC ID unclear** | SwitchDrop couldn’t identify the DLC. Check the package and refresh the paired inventory. |
| **ID unconfirmed** | The metadata header declares an ID, but SwitchDrop couldn’t validate the archive content. Check the original package. |

## Transfer results

Check **Installed** and **Failed** in Sphaira before disconnecting. Press **⌘.** to cancel. Completed installations stay in place, and SwitchDrop never automatically resends a batch.

Choose **Retry** to queue interrupted, unrequested or partially read packages again from the beginning. Reconnect any external drive first. SwitchDrop keeps completed transfers and confirmed matches out of the retry. If USB is ready and only the retried files need approval, the confirmation opens immediately. Otherwise, review the queue and choose **Install…** when ready.

| Status | Meaning |
| --- | --- |
| **Sent** | Sphaira received all expected data. Installation is unconfirmed. |
| **Verified** | The paired inventory contains the exact title ID and version after the session. |
| **Already present** | The ID and version matched both before and after the batch. |
| **Seen before** | The version matched a previous inventory, but the latest check was inconclusive. |
| **Unverified** | Sphaira read only part of the package and SwitchDrop couldn’t confirm a current match. |
| **Not requested** | Sphaira never opened the file. |
| **Check on Switch** | The post-transfer inventory showed no exact match. Check Sphaira for the result. |
| **Interrupted** | Sphaira opened the file but didn’t send a close request. Check the console before choosing **Retry**. |

For NSP and NSZ, SwitchDrop counts the PFS0 header and declared payloads, excluding padding. For XCI and XCZ it counts the entire image. Repeated reads count once. An inventory match alone can’t establish which console received a file, whether its contents match its name or whether it’s licensed or playable.

## How SwitchDrop identifies DLC

For NSP and NSZ packages, SwitchDrop compares title IDs from `.tik` and `.cert` entries with IDs in the filename and checks the exact parent game ID. The edition check covers identifiable DLC and can’t catch every mislabeled file.

For DLC without a ticket or certificate, look below the package name.

| Label | Source |
| --- | --- |
| **CNMT header** | The single `.cnmt.nca` archive declares a DLC ID. Its header doesn’t supply a version. |
| **CNMT · TitleDB** | The [offline catalog](catalog.md) matches the metadata and payloads to a title ID and version. |
| **CNMT · Switch** | The paired inventory matches the metadata and payloads to one installed title ID and version. |

SwitchDrop can read the [metadata archive header](https://switchbrew.org/wiki/NCA_Format) offline with the same local configuration used for [signature checks](#archive-signature-checks). The header must identify a metadata archive, match its size and contain a DLC ID. SwitchDrop skips direct reading if the header is unreadable or several metadata archives are present.

With validated archive content, a declared ID can identify DLC even without a filename ID, catalog entry or prior installation. The ID must agree with other available records. Switch Control must still confirm the installed base game.

### Matching archive content

SwitchDrop hashes the single `.cnmt.nca` metadata archive and each uncompressed `.nca` payload. The first 16 bytes of every SHA-256 digest must match the corresponding content ID. The lookup excludes compressed payloads, extra files, multiple metadata archives and packages with more than 16 payloads.

SwitchDrop looks up the metadata ID and exact set of payload IDs in the offline catalog. If the catalog has no entry, an inventory lookup requires a Switch Control build that reports content IDs, complete SD and internal storage scans and one consistent registration. Identical copies count once. Conflicting IDs or versions block the transfer.

## Archive signature checks

Hover over the package name or status for the signature result. These orange warnings alone don’t block a transfer. The DLC and edition checks still apply, and Sphaira may reject the package.

| Warning | Meaning |
| --- | --- |
| **Authenticity failed** | A Nintendo signature didn’t match an archive header. The tooltip names the affected metadata or content archive. |
| **Can’t check signature** | SwitchDrop couldn’t read the configured key file or an archive header, or the signature generation is unsupported. |

SwitchDrop uses the local `header_key` entry in `~/.config/eshop-version/common.keys` when you add NSP or NSZ files. It ships only the public verification keys and never saves or uploads your header key. If the file is absent, the tooltip says signatures weren’t checked. Remove and re-add packages after changing your configuration.

SwitchDrop checks the fixed-key RSA-PSS signature on each NCA header, including the header retained in compressed NCZ entries, and rechecks the header bytes before sending. A passing signature authenticates the signed header only. It can’t establish the integrity of every payload byte, ticket validity or ownership. This check excludes XCI and XCZ images.
