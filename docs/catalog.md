# Content Catalog and privacy

Open **SwitchDrop → Content Catalog…** or **More (…) → Content Catalog…** to see the offline DLC record count, TitleDB revision and last successful check. Click the information button to review sources and the optional Nintendo eShop setting.

| To do this | Choose |
| --- | --- |
| Refresh metadata on your Mac, even with no Switch connected | **Content Catalog… → Check Now** |
| Compare queued packages with the [paired Switch](transfers.md#switch-control-setup) | **More → Check Inventory** |
| Update the app itself | [Download the latest DMG](https://github.com/DavidAGInnovation/SwitchDrop/releases/latest/download/SwitchDrop.dmg) and [replace your copy](../README.md#install-switchdrop-on-your-mac) |

Opening or refreshing the catalog never reads or displays your Switch library. SwitchDrop can [identify supported DLC](transfers.md#how-switchdrop-identifies-dlc) offline. It still needs the paired Switch over Wi-Fi to confirm which game edition is installed.

## Automatic updates

**Automatically check for updates** is on by default. SwitchDrop checks public metadata when you open the window if a check is due, then every 24 hours while it stays open.

- If either TitleDB input changes, SwitchDrop downloads both files from the same revision and rebuilds the catalog locally. The two inputs total about 138 MB before compression. Unchanged inputs skip the large downloads.
- An open queue keeps its original catalog. After you quit and reopen SwitchDrop, it checks saved packages against the current catalog.
- If a source fails, SwitchDrop keeps the previous data where available. Check **Content Catalog…** for details.

## Sources and privacy

Automatic checks refresh public lists. **Check Now** also looks up individual games from queued packages. An empty queue triggers no title-specific requests.

| Source | Used for |
| --- | --- |
| [TitleDB](https://github.com/blawar/titledb) | Version histories and offline DLC identification by metadata and payload IDs. |
| [Ghost Land](https://data.ghostland.at/nx/owned.txt) and [nx-versions](https://github.com/16BitWonder/nx-versions) | Public title IDs and revisions. |
| [scene.cat](https://scene.cat/?cat=nsw) | Recent update notes. SwitchDrop reads the recent feed, requests matching release numbers and checks the exact patch ID. |
| [Nintendo eShop US](https://www.nintendo.com/us/store/) | Optional game and DLC names and relationships, including bundle members. Regional availability varies. |

**Include Nintendo eShop (US)** is off by default. When enabled, **Check Now** sends queued base game IDs and related store product IDs to Nintendo using an anonymous storefront session. Turning it off stops future lookups and retains cached names.

Public sources receive no console credentials, inventory lists, filenames, package files or hashes. Requests for individual release notes can reveal interest in a game. Public records can lag, differ or omit titles.

## Local storage

SwitchDrop writes files atomically in `~/Library/Application Support/SwitchDrop/`. It checks the SHA-256 checksum of each catalog cache on load.

- `Queue-v1.plist` stores the ordered list of package paths, file sizes, modification dates, available header digests and transfer results. These paths can reveal game names and folder locations. **Clear List** removes the saved queue. SwitchDrop checks the original files again when reopening the app.
- `Content-v1.cache` contains public version lists, game IDs used for release lookups and requested storefront metadata. These records may reveal which games were checked. Live installed versions, pairing data and package paths are excluded.
- `TitleDB-v1.cache` contains the validated DLC catalog and its revision. If the file is missing or damaged, SwitchDrop falls back to the bundled snapshot. The paired lookup remains available even if neither catalog loads.

## Catalog provenance

The app bundles 11,323 DLC records from [TitleDB revision `78681d4`](https://github.com/blawar/titledb/tree/78681d452e2002a9911b3ca6b4caddb4e25febcd). TitleDB is a community-maintained metadata source distributed under the [MIT license](../Sources/SwitchDrop/Catalog/TitleDB-LICENSE.txt).

[The updater](../Sources/SwitchDrop/TitleDB.swift) reads the latest commit on TitleDB’s master branch over HTTPS. It checks the license ID, file sizes and Git blob IDs, then uses the same selection rules as the bundled catalog. It rejects older revisions, conflicting mappings and drops of more than 10% in record count. The bundled snapshot has a pinned SHA-256 digest.

[Reproduce or update the bundled catalog](development.md#bundled-catalog)
