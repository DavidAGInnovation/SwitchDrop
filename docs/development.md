# Build and test SwitchDrop

To install the released app, [use the DMG](../README.md#install-switchdrop-on-your-mac). The steps below are for working on the source.

## Build locally

Install Homebrew and Xcode with the macOS 26 SDK or later. Run these commands from the repository root.

```sh
brew install libusb openssl@3
./build.sh
open .build/SwitchDrop.app
```

[The build script](../build.sh) bundles libusb, statically links OpenSSL’s libcrypto for reading encrypted headers, includes both licenses and applies a local ad hoc signature. SwitchDrop uses the macOS Security framework to verify archive signatures.

For a macOS 26 distribution build, use libraries built for macOS 26 or earlier. Set `OPENSSL_PREFIX` to a compatible OpenSSL 3 prefix if Homebrew targets a newer system. Use the same prefix for builds and tests. For direct SwiftPM builds outside the default Apple silicon Homebrew path, also run `export LIBUSB_PREFIX="$(brew --prefix libusb)"`.

The USB implementation follows [Sphaira 1.1.6](https://github.com/NaGaa95/sphaira/tree/1.1.6). SwitchDrop dynamically links [libusb](https://libusb.info/) under LGPL 2.1 or later. The [v0.3.1 release](https://github.com/DavidAGInnovation/SwitchDrop/releases/tag/v0.3.1) includes the libusb 1.0.30 source archive. You can rebuild the app with a compatible replacement library.

## Notarize a release

For distribution, sign the bundled libusb library first, then the app, using Developer ID Application, a secure timestamp and the hardened runtime. Keep the signing team’s `notarytool` profile in Keychain.

1. Archive the signed app with `ditto -c -k --keepParent SwitchDrop.app SwitchDrop.zip`. Submit the ZIP with `xcrun notarytool submit SwitchDrop.zip --keychain-profile "$NOTARY_PROFILE" --wait`. Check for `Accepted` and review the submission log.
2. Run `xcrun stapler staple SwitchDrop.app` before packaging it. Build the DMG from that app and sign the DMG with the same Developer ID and a secure timestamp.
3. Submit the signed DMG with the same command, replacing `SwitchDrop.zip` with `SwitchDrop.dmg`. After acceptance, review the log and run `xcrun stapler staple SwitchDrop.dmg`.
4. Validate both tickets with `xcrun stapler validate` on the DMG and the app inside it. Check the DMG with `spctl --assess --type open --context context:primary-signature -vv SwitchDrop.dmg` and the mounted app with `syspolicy_check distribution`.
5. Generate `shasum -a 256 SwitchDrop.dmg > SwitchDrop.dmg.sha256` after stapling. Publish the DMG and checksum together and verify a fresh download.

See [Apple’s notarization guide](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) for profile setup and submission logs.

## Run tests

```sh
swift test
```

The default tests use temporary storage, simulated catalog responses and simulated USB requests. They cover mixed batches, wrong editions, timeouts and cancellation. The following checks are opt-in. Set the relevant environment variables when running `swift test`.

### Local package checks

With your [local signature configuration](transfers.md#archive-signature-checks) in place, set both variables for the [signature test](../Tests/SwitchDropTests/SignatureTests.swift).

- `SWITCHDROP_SIGNED` points to a signed NSP.
- `SWITCHDROP_BAD_SIGNATURE` points to a ticketless DLC NSP for base game ID `010051C0134F8000` with a failed metadata signature, valid archive content and a matching `[title ID][vN]` filename.

The test disables the catalog for the DLC and uses temporary copies to check missing and conflicting filename IDs. A simulated USB peer confirms that the matching game permits transfer while the warning stays visible. The original files remain untouched.

### Catalog and public sources

| Variable | Check |
| --- | --- |
| `SWITCHDROP_TITLEDB=/path/to/pinned/inputs` | Compare the Swift generator’s output with the bundled digest. |
| `SWITCHDROP_LIVE_TITLEDB=1` | Download the full catalog from GitHub without modifying the app’s cache. |
| `SWITCHDROP_STORE_GAME` | Supply a 16-digit hexadecimal base game ID for a standalone public refresh and offline cache test. |
| `SWITCHDROP_LIVE_CONTENT=1` | Read the paired inventory and query live public sources, including US storefront lookups for **installed games**. Optionally set `SWITCHDROP_LOCAL_DLC` to a matching signed package to check local metadata. |

These tests make no USB transfers. The live inventory test runs separately from the app’s [Content Catalog](catalog.md), which limits game-specific lookups to queued packages.

### Paired Switch and USB

For a read-only check, run `SWITCHDROP_CHECK="/path/to/packages" swift test`. This probes USB descriptors, reads the packages and queries the [paired inventory](transfers.md#switch-control-setup). To assert a CNMT match for a single file, also set `SWITCHDROP_EXPECT_CNMT` to its uppercase 16-digit title ID.

To test the live USB handshake and mid-session game check, open Sphaira’s **USB** tab and wait for the file list. Point the test at one identified DLC whose base game is installed on the paired Switch.

```sh
SWITCHDROP_EMPTY_SESSION=1 SWITCHDROP_CHECK="/path/to/installed-dlc.nsp" swift test
```

The test removes the base game only from its in-memory starting inventory. It simulates file requests while checking the actual game list over Wi-Fi. The real USB session receives an empty list and ends with zero packages. Reopen the USB tab before the next transfer.

## Bundled catalog

Normal builds use the bundled snapshot without downloading catalog inputs. This command reproduces the snapshot and compares it with the bundled copy.

```sh
python3 Scripts/catalog.py --check
```

Add `--source /path/to/inputs` to use local copies of `cnmts.json`, `ncas.json` and `LICENSE`. [The generator](../Scripts/catalog.py) verifies pinned input digests before joining the two JSON files. The NCA index lacks a version field, so the generator includes only single-version DLC with a unique metadata archive, an explicit matching parent game and matching payload records. The result contains only IDs and versions.

Before publishing a release, compare the pinned revision with TitleDB’s latest commit. To update the snapshot, follow these steps.

1. Review the upstream revision and input hashes. Update the generator pins and run `python3 Scripts/catalog.py`.
2. Review the diff. Update `CatalogSource.bundled` in [TitleDB.swift](../Sources/SwitchDrop/TitleDB.swift) and the digest in [DLCCatalog.swift](../Sources/SwitchDrop/DLCCatalog.swift).
3. Update the revision and count in [Catalog provenance](catalog.md#catalog-provenance) and the count in [CNMTTests.swift](../Tests/SwitchDropTests/CNMTTests.swift). Rebuild and run the tests.
