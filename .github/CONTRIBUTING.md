# Building and contributing

Build MacLens from source and send your change from a fork.

## Requirements

- macOS 13 Ventura or later runs the app.
- Xcode 27. Release builds use Xcode 27.2.
- A network connection. Xcode fetches [Sparkle](https://sparkle-project.org) 2.10.1, and the engine script downloads the released sources of the image libraries.
- For release builds only: npm `create-dmg` 8.1.0, installed with `npm install --global create-dmg@8.1.0 --allow-scripts=fs-xattr,macos-alias`.

## Build the engine and the app

The app links four image libraries (LibRaw, libwebp, libjpeg-turbo and libjxl), so build them first. Run this from the repository root, with the build folder outside the source tree:

```sh
ENGINE_BUILD_DIR="$HOME/.cache/maclens-engine" /bin/sh scripts/build-engine.sh
```

The script stops if `ENGINE_BUILD_DIR` is unset. It builds each library for Apple Silicon and Intel at a 13.0 deployment target and packages `LibRaw.xcframework`, `WebP.xcframework`, `TurboJPEG.xcframework` and `JXL.xcframework` in `MacLensKit/Engine/`. Git ignores the xcframeworks.

1. Open `MacLens.xcodeproj`.
2. Select the `MacLens` scheme.
3. Press ⌘R.

The checked-in project signs with Writronic's team. Set your own under Signing & Capabilities, and keep that change out of your pull request. MacLens asks for Full Disk Access in its Welcome window, and each signing identity needs its own Full Disk Access switch. [The Welcome window](../docs/README.md#the-welcome-window) walks through it.

## Find the right code

- `MacLens/` holds the views and the app. Only `MacLensApp.swift` imports `MacLensKit` and Sparkle.
- `MacLensKit/` holds the framework behind the views: reading and saving pictures, thumbnails, folders, metadata and file actions, plus the image library xcframeworks in `Engine/`.
- `Packages/MacLensInterface/` is a local package with no dependencies: protocols, `Sendable` structs and `MacLensError`.
- `Packages/CArchive/` is a local package that gives Swift the system `libarchive`.
- `MacLensQuickLook/` holds the Quick Look preview and thumbnail extensions.
- `VideoEngine/` holds the video engine that MacLens downloads on request.
- `Config/` holds the `Info.plist` and entitlements files.
- Code carries no comment lines; explain the why in the commit body. Localization notes and lines a tool reads (shebang, swift-tools-version, lint directives) stay.

The Swift folders are synchronized with the project, so a new Swift file there needs no edit to `project.pbxproj`.

The app runs down to macOS 13. Put every `#available` gate in `MacLens/Views/Shared/Availability.swift`, or in `MacLensKit/Engine/KitAvailability.swift` for code in the framework. Use `ObservableObject` and `@Published`, because `@Observable` needs macOS 14.

## Add or change a string

Every interface string ships in 11 languages: en, tr, de, fr, es, ru, nl, ja, zh-Hans, ar and pl. A view writes `Text("English sentence", tableName: "Table")`. The English sentence is the key. Add it to `MacLens/Resources/l10n/en.lproj/Table.strings` with a value equal to the key, then add the same key with its translation to the same file in the other ten `.lproj` folders. Plural strings live in `Batch.stringsdict` and `Gallery.stringsdict`.

## Send a change

1. Search the [issues](https://github.com/writronic/MacLens/issues) for related work. Open an issue before a large change.
2. Fork the repository and clone your fork.
3. Create a branch from `main`.
4. Build and try the change, then commit and push the branch to your fork.
5. Open a pull request against `main`. Keep one change in each pull request, and rebase when `main` moves.

Write commit subjects in the imperative, in sentence case, under 72 characters, for example `Fix crash on empty folder`. Say why in the body, and say what you ran.

## Build a release

`scripts/build.sh` is the GitHub Actions release build, run by `.github/workflows/release.yml`. It needs `create-dmg` 8.1.0 (see Requirements), a clean checkout, a project build number above the last `sparkle:version` in `appcast.xml`, `--output` (an absolute folder outside the checkout), `--keychain` (an absolute path to the keychain that holds the Developer ID identity; notarytool finds the profile `macLens` by its default search), optionally `--tag vX.Y.Z` (it must match the project's version), and these environment variables: `SPARKLE_PRIVATE_KEY`, `MACLENS_SIGNING_IDENTITY` (a Developer ID Application name or a SHA-1 selector), `MACLENS_APPLE_TEAM_ID` and `MACLENS_RELEASE_BUILD` (an absolute build folder outside the checkout). It uploads only to Apple's notary service, never to GitHub. A fork that ships builds needs its own Sparkle key pair and feed URL in `Config/MacLens-Info.plist`.

## Report a security issue

Send a vulnerability report through the private route in [SECURITY.md](../SECURITY.md). Use the issue tracker for ordinary bugs. Everyone who takes part follows [CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md).

## Related

- [README](../README.md)
- [User guides](../docs/README.md)
- [License](../LICENSE)
