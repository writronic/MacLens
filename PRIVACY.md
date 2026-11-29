# Privacy Policy

**Last Updated:** November 2026

MacLens is a free, open-source macOS image viewer. **MacLens does not collect, store, or transmit any personal data.** The exceptions are the requests listed under Network Activity. The full source code is at [github.com/writronic/MacLens](https://github.com/writronic/MacLens), so you can check these claims.

---

## Data Collection

MacLens does **not** collect personal information, usage analytics, telemetry, crash reports, device identifiers, location data or your pictures. No analytics, advertising, or tracking SDKs are included.

---

## Local Data

MacLens keeps these on your Mac, and [Your data on this Mac](docs/README.md#your-data-on-this-mac) lists every place:

- Your settings, keyboard shortcuts, recent files and favorite folders, in the `com.writronic.maclens` preferences domain
- When **Keep a list of recent files** is on, your recent files also go to macOS's own Open Recent list, which macOS keeps outside that domain
- The video engine, if you download it, in `~/Library/Application Support/MacLens/VideoEngine/`
- Desktop pictures you set, in `~/Library/Application Support/com.writronic.maclens/Desktop Pictures/`
- Temporary files for archive pages, downloads, motion-photo clips and edits, in your Mac's temporary folder
- Pasted and downloaded pictures, and pictures you import with no folder open, in the same folder: MacLens deletes them when it quits
- Thumbnails stay in memory and are never written to disk
- Ratings, fields, tags and edits you save go into your own picture files, or into an `.xmp` file beside a RAW file

---

## Network Activity

MacLens includes [Sparkle](https://sparkle-project.org) for update checks:

- A check runs only when you turn on **Automatically check for updates** in Settings, General, or choose **Check for Updates…**
- A check connects to `raw.githubusercontent.com`
- A check names MacLens and its version, and sends no system profile
- Installing an update downloads the file the update feed names

A web address you paste or type makes MacLens download the file at that address from its server. MacLens keeps no cookies, cache or passwords from that download on disk.

The video engine is a download you choose. MacLens fetches it from GitHub, and GitHub sees your IP address, as with any download.

With **Automatically update MacLens’s engine** on, MacLens checks GitHub for a newer engine once a week while it runs.

When the Inspector shows a photo with a location, Apple Maps receives that location to draw the map.

When you open a Visual Look Up result, macOS sends Apple a visual search query. It is tied to a random identifier and not to your Apple Account ([Apple's Search & Privacy](https://www.apple.com/legal/privacy/data/en/siri-suggestions-search/)).

Beyond these, MacLens makes **zero network requests**.

---

## Data Deletion

- **Reset Settings…** in Settings, General deletes your settings and keyboard shortcuts
- **Clear Menu** in File, Open Recent empties the recent files list, in MacLens and in macOS
- **Remove “…” from Favorites** in the Go menu removes a favorite folder
- **Remove…** in Settings, Video deletes the video engine
- Removing `~/Library/Application Support/com.writronic.maclens/` deletes the desktop pictures MacLens made
- Moving MacLens to the Trash leaves its data behind, and [Remove it](docs/README.md#remove-it) lists each place to delete by hand

---

## Contact

- **GitHub Issues:** [github.com/writronic/MacLens/issues](https://github.com/writronic/MacLens/issues)
