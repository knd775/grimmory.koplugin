**QR pairing fork** — See [installation and limitations](PAIRING.md). The built-in updater follows this fork.

# grimmory.koplugin

> [!WARNING]
> This is ALPHA software and WILL have bugs or other inadvertent behaviors.
> 
> Beware, that makes you an ALPHA tester.  This software may require you to
> erase data on your device, or on your Grimmory server.
>
> Please report any bugs or issues.

Read your books from Grimmory, sync your shelves, and track reading
progress automatically. [EPUB highlight and note sync](PAIRING.md#epub-annotations) is optional.

## Installation

Download the [latest release][latest-plugin] file and extract it to
your KOReader plugin folder.  Then, restart KOReader.

The Grimmory plugin is under "Tools" (🛠️) for configuration.

## Automatic sync

Under **Tools → Grimmory → Automatic Sync**, progress uploads default to every three minutes after a page change and on close or suspend. Explicitly disabled settings stay off. Keep **Sync Reading Progress** enabled under **Sync Configuration**. Power-off uploads and automatic Wi-Fi activation are optional.

For linked books, KOReader records page turns locally. The progress timer sends only the latest pending position per book and stops when caught up. Failed uploads survive restarts. Closing a book while online is the most reliable handoff because some devices suspend before an upload finishes. Opening or resuming a book still checks for newer remote progress.

**Periodically Sync Library** handles shelves, downloads, reading sessions and enabled annotations. It defaults off for new installs. Upgrading with periodic sync enabled keeps library sync on at 120 minutes or the previous interval if longer. Adjust both intervals independently. Use **Sync Everything Now** for an immediate full sync.

## Updating

Use **Tools → Grimmory → About Grimmory Sync → Check for Updates** and restart KOReader. If that menu is missing, install the [rebuilt prerelease][latest-plugin] manually once.

## License

Distributed under the terms of the [AGPL-3.0 License](./LICENSE).

[latest-plugin]: https://github.com/knd775/grimmory.koplugin/releases/download/v0.1.4-qr/grimmory.koplugin.zip
