# SwitchDrop

Send games, updates and DLC from your Mac to your Nintendo Switch over USB. Drop files or a folder into SwitchDrop and confirm the whole batch once.

[Website](https://davidaginnovation.github.io/SwitchDrop/) · **[Download SwitchDrop v0.4.0 (.dmg)](https://github.com/DavidAGInnovation/SwitchDrop/releases/download/v0.4.0/SwitchDrop.dmg)** · [Release notes](https://github.com/DavidAGInnovation/SwitchDrop/releases/tag/v0.4.0) · [SHA-256 checksum](https://github.com/DavidAGInnovation/SwitchDrop/releases/download/v0.4.0/SwitchDrop.dmg.sha256)

Requires an **Apple silicon Mac running macOS 26 or later**. The DMG includes libusb.

<p align="center">
  <img src="docs/images/queue.png" width="740" alt="Example queue with Cloud Harbor and its update ready to install and three DLC packages waiting for the game">
</p>

## Install SwitchDrop on your Mac

SwitchDrop v0.4.0 was signed with Developer ID. Apple notarized both the app and the disk image.

1. [Download SwitchDrop.dmg](https://github.com/DavidAGInnovation/SwitchDrop/releases/download/v0.4.0/SwitchDrop.dmg). If you’re updating, finish any transfers and quit SwitchDrop.
2. Open the disk image and drag **SwitchDrop** into **Applications**. If you already have a copy in your personal Applications folder, replace it there.
3. Eject the disk image and open **SwitchDrop** from Applications.

### Verify the download

To check the download before opening it, save the DMG and its [SHA-256 checksum](https://github.com/DavidAGInnovation/SwitchDrop/releases/download/v0.4.0/SwitchDrop.dmg.sha256) in Downloads with their original filenames. Run these commands in Terminal.

```sh
cd ~/Downloads
shasum -a 256 -c SwitchDrop.dmg.sha256
```

Look for `SwitchDrop.dmg: OK`. **Stop if the checksum differs or macOS reports damage or malware.**

## Send your first batch

For **games and updates**, you need [Sphaira](https://github.com/NaGaa95/sphaira) on the Switch and a USB data cable. These transfers work offline. For **DLC**, [pair Switch Control](docs/transfers.md#switch-control-setup) over Wi-Fi so SwitchDrop can check the installed game edition.

1. Quit other USB transfer apps. In Sphaira, choose **Y → Menus → Install → USB**. If you see **Finished**, press **B** and reopen the USB tab.
2. Connect the cable and look for **USB connected** in SwitchDrop. If you use Switch Control, make sure the paired Switch is the one connected by USB.
3. Drop **NSP, NSZ, XCI or XCZ** files or folders into SwitchDrop, or press **⌘O**. You can add a game, its update and DLC in any order.
4. Review the queue. Hover over a [blocked package](docs/transfers.md#blocked-packages) to see why SwitchDrop will skip it. Use **Remove Matches** to leave out files that match the paired Switch by title ID and version.
5. Click **Install…** and confirm once. Keep Sphaira’s USB tab open and stay connected to Wi-Fi if paired. Press **⌘.** to cancel.

**After game** means the DLC is included in your batch. SwitchDrop sends the game first. Once the paired Switch confirms the exact game ID is installed, the waiting DLC transfers automatically.

**Check Installed and Failed in Sphaira before disconnecting.** In SwitchDrop, **Sent** confirms the USB transfer. **Verified** means the paired Switch reported the matching title ID and version after the transfer.

### Retry an interrupted transfer

SwitchDrop saves your queue on this Mac. Reopen the app, reconnect any external drives and select **Check Files** if prompted. Choose **Retry** to requeue unfinished packages from the beginning. Review the batch and confirm before sending. **Clear List** deletes the saved queue and leaves your original files in place.

## Content Catalog

Open **More (…) → Content Catalog…** to refresh the offline DLC catalog or turn off automatic daily checks. Catalog checks update metadata only. Use **More → Check Inventory** to compare queued files with your paired Switch.

---

[Transfers and troubleshooting](docs/transfers.md) · [Catalog sources and privacy](docs/catalog.md) · [Developer guide](docs/development.md)
