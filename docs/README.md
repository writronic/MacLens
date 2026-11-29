# MacLens documentation

Read the [project overview](../README.md) to see what MacLens does, then start with the first guide below.

## Using MacLens

- [Getting started](#getting-started): go through the Welcome window, open a picture, and see the formats MacLens opens.
- [Viewing pictures](#viewing-pictures): zoom, rotate, flip, change the background, and choose the tools in the toolbar and the status bar.
- [Moving through a folder](#moving-through-a-folder): step, jump, sort, find a name, and keep the folders you use.
- [Thumbnails and Contact Sheet](#thumbnails-and-contact-sheet): see the whole folder as a strip or a grid.
- [Inspector](#inspector): read a picture's details, rate it, and edit its fields.
- [Live Text](#live-text): select and copy the text in a picture.
- [Editing pictures](#editing-pictures): crop, adjust color, change the size, and sample a color.
- [Saving, exporting and converting](#saving-exporting-and-converting): write a picture in another format, and make it smaller without changing a pixel.
- [Batch Resize](#batch-resize): resize and convert many pictures at once.
- [Archives and comic books](#archives-and-comic-books): read the pictures inside a `.zip`, `.rar`, `.7z` or `.cbz` file.
- [Video](#video): play videos with Apple’s engine or with MacLens’s engine.
- [Animations, Live Photos and slideshows](#animations-live-photos-and-slideshows): play animated pictures and Live Photos, and run a slideshow.
- [File actions](#file-actions): rename, duplicate, move, delete, copy and share.
- [Printing and desktop pictures](#printing-and-desktop-pictures): print or export a PDF, and set a picture as your wallpaper.
- [Finder, Shortcuts and Default Viewer](#finder-shortcuts-and-default-viewer): preview more formats in Finder, run MacLens from Shortcuts, and open your pictures in MacLens.
- [Your data on this Mac](#your-data-on-this-mac): see what MacLens keeps and writes, and how to remove it.
- [Troubleshooting and FAQ](troubleshooting.md): look up a message and fix it.
- [Privacy](../PRIVACY.md): read what MacLens stores on your Mac and what it sends.

## Building MacLens

- [Building and contributing](../.github/CONTRIBUTING.md): build the engine and the app, and send a change from a fork.
- [Security policy](../SECURITY.md): report a vulnerability.
- [Code of Conduct](../CODE_OF_CONDUCT.md): read the participation guidelines.

## Getting started

Go through the Welcome window, open a picture, and see the formats MacLens opens.

### Install MacLens

Download the DMG from the [latest release](https://github.com/writronic/MacLens/releases/latest), open it and drag MacLens to Applications. Or use [Homebrew](https://brew.sh):

```sh
brew install --cask writronic/tap/maclens
```

MacLens needs macOS 13 Ventura or later.

### The Welcome window

The first time you open MacLens, the **Welcome** window walks you through the setup. Click **Grant Permission**, turn on **MacLens** in **Full Disk Access**, then quit and reopen MacLens if macOS asks. Under **Video Engine**, choose **Apple’s engine**, or click **Download** to get **MacLens’s engine**, which plays more formats. The download goes on while you finish the setup. Click **Next**, then **Let’s Go!** to open the viewer.

### Open a picture

Choose **File → Open…** (⌘O), or drag a picture or a folder onto the window. You can also:

- Paste a picture, a file, a path, a web address or base64 text with **Edit → Paste** (⌘V).
- Type a path, a web address or base64 text in **Go → Go to Folder…** (⇧⌘G). MacLens downloads the file at a web address and shows it.
- Choose **Open With** on a picture in Finder and pick MacLens.

Opening one picture lists every picture in its folder, and [Sort and subfolders](#sort-and-subfolders) shows how to turn that off. Press → for the next picture and ← for the previous one. After the last picture, the first one shows again.

### Formats

MacLens opens the picture formats macOS reads, and reads more itself, such as `.qoi`, `.pcx`, `.xcf`, `.psb`, `.svg` and base64 text files (`.b64`). It also opens archives and videos: see [Archives and comic books](#archives-and-comic-books) and [Video](#video).

<details>
<summary><b>All picture formats</b>: 97 extensions, including <code>.jpg</code>, <code>.heic</code>, <code>.avif</code>, <code>.webp</code> and camera RAW files</summary>

**Pictures**: `.apng`, `.astc`, `.atx`, `.avci`, `.avif`, `.axr`, `.b64`, `.bmp`, `.cur`, `.cut`, `.dcm`, `.dds`, `.dib`, `.dicom`, `.emf`, `.exr`, `.flif`, `.fpx`, `.gif`, `.hdr`, `.heic`, `.heics`, `.heif`, `.hif`, `.icns`, `.ico`, `.j2c`, `.j2k`, `.jfif`, `.jp2`, `.jpe`, `.jpeg`, `.jpf`, `.jpg`, `.jpx`, `.jxl`, `.ktx`, `.ktx2`, `.livp`, `.mpo`, `.pbm`, `.pcd`, `.pct`, `.pcx`, `.pfm`, `.pgm`, `.pic`, `.pict`, `.png`, `.ppm`, `.psb`, `.psd`, `.pvr`, `.qoi`, `.sgi`, `.svg`, `.svgz`, `.tga`, `.thm`, `.tif`, `.tiff`, `.wbmp`, `.webp`, `.wmf`, `.wpg`, `.xbm`, `.xcf`, `.xpm`

**Camera RAW**: `.3fr`, `.arw`, `.cr2`, `.cr3`, `.crw`, `.dcr`, `.dng`, `.dxo`, `.erf`, `.fff`, `.iiq`, `.kdc`, `.mdc`, `.mef`, `.mos`, `.mrw`, `.nef`, `.nefx`, `.nrw`, `.orf`, `.pef`, `.raf`, `.raw`, `.rw2`, `.rwl`, `.sr2`, `.srf`, `.srw`, `.x3f`

This list is from macOS 27, and an older macOS reads a few fewer.

</details>

## Viewing pictures

Zoom in on the details, turn a picture, and choose what sits behind it.

### Zoom

Use the **View** menu. **Actual Size** (⌘0) shows the picture at its original size, **Zoom In** (⌘+) and **Zoom Out** (⌘−) change the zoom step by step, and **Zoom to Fit** (⌘9) fits the whole picture in the window. **Fit Width** and **Fit Height** fit one side, and **Fill Window** covers the whole window. **Keep Zoom** keeps the zoom, rotation and flip when you go to the next picture.

A pinch on the trackpad zooms too. **Scroll wheel** in **Settings → Navigation** chooses whether the mouse wheel zooms, steps through the folder or scrolls, and **Double-click** in **Settings → Mouse & Trackpad** chooses what a double-click on the picture does.

In a zoomed picture, the Zoom Navigator shows where you are. The arrow keys and two fingers on the trackpad move the picture.

### Rotate and flip

Choose **Tools → Rotate Left** (⌘L) or **Rotate Right** (⌘R) to turn the picture by a quarter turn, and **Flip Horizontal** or **Flip Vertical** to mirror it. **File → Save** (⌘S) writes the change into the file.

### Background

Choose **View → Background** to pick what shows behind the picture, from **Transparent** and **Checkerboard** to **Near Black**. **Next Background** (B) moves to the next one.

### Toolbar and status bar

The toolbar shows the file name and its place in the folder, such as *IMG_1234.HEIC – 3 of 120*. The status bar at the bottom shows the picture's size in pixels, the file size, the format and the zoom.

**View → Hide Interface** (⌥Z) hides both bars and the window's title bar controls, so you see only the picture. In full screen the bars hide, and the toolbar comes back with the menu bar when you move the pointer to the top of the screen.

Choose **View → Customize Toolbar…** to pick the tools in both bars.

### Windows and tabs

**File → New Window** (⌘N) and **New Tab** (⌘T) open another window or tab. **View → Float on Top** keeps the window above other windows, and **View → Side by Side** shows the picture and the next one together, at the same height. When you open several pictures at once, one window shows only those pictures.

## Moving through a folder

Step, jump, sort, find a name, and keep the folders you use.

### Step and jump

Press → or ↓ for the next picture and ← or ↑ for the previous one, and hold the key to keep stepping. Home and End show the first and last picture. On a trackpad, swipe left or right with two fingers to show the next or previous picture.

The **Go** menu holds the other ways to move: **Back** and **Forward** through the pictures you viewed, **Next Folder**, **Next 10 Items**, **Random Item**, and **Go to Item…**, which shows a picture by its number.

### Sort and subfolders

**View → Sort By** orders the folder by name, kind, size, date or at random. **View → Include Subfolders** adds the pictures in the folders inside it. MacLens updates the list when files are added, removed or renamed.

To see only the picture you open, turn off **Show all images in the folder** in **Settings → Navigation**. The title then shows *1 of 1*. Opening a folder, or several pictures at once, still lists them all. The change applies to the next picture you open.

### Find a name

Choose **Edit → Find → Find…** (⌘F), or click the magnifying glass in the toolbar, and type part of a name. MacLens lists the matching pictures in the folder, whatever their capitals and accents. Choose one, or press Return for the first, to show it.

### Recent files and favorites

**File → Open Recent** lists the files you open while **Keep a list of recent files** is on in **Settings → General**. **Pin in Open Recent** keeps a file at the top of the list. With the list on, **Open the last image at launch** reopens the picture you were viewing.

**Go → Add Folder to Favorites…** keeps a folder in the **Go** menu, up to ten of them.

## Thumbnails and Contact Sheet

See the whole folder at once, as a strip beside the picture or as a grid.

**View → Thumbnails** (⌥⌘2) shows a strip of thumbnails, and choosing it again hides the strip. Click a thumbnail to show that picture. Right-click the strip's background to move it to the **Top**, **Bottom** or **Left**, and drag its edge to change its size.

**View → Contact Sheet** (⌥⌘6) fills the window with a grid of the folder. Double-click a thumbnail to open the picture, and use the slider in the header to change the thumbnail size.

Right-click a thumbnail for **Show in Finder**, **Copy**, **Move to Trash** and more, or drag it to another app or to Finder.

## Inspector

Read a picture's details, rate it, and edit its fields.

Choose **Tools → Show Inspector** (⌘I). The Inspector is a floating panel that follows the picture you are viewing. It shows the file details, the camera data, the location on a map, and your Finder tags.

Give a picture zero to five stars under **Rating**, or press 0 to 5. Type a **Title**, a **Caption** and the other fields under **Details**. **Remove Metadata…** deletes the rating, location, camera details, title and caption from the file, and **Remove Location Info** deletes the location. You cannot undo either.

MacLens writes each change into the file. For a camera RAW file, it writes the rating and fields into an `.xmp` file next to it and leaves the RAW file alone. If a format cannot hold a change, the Inspector says *This format can’t store this change.*

## Live Text

Select and copy the text in a picture.

MacLens finds the text in a picture and marks it. Drag over the text to select it, then press ⌘C to copy it. MacLens also asks for Visual Look Up, so you can look up what the picture shows. The analysis runs on your Mac. Read [Privacy](../PRIVACY.md) for what happens when you open a Look Up result.

## Editing pictures

Crop, adjust color, change the size and sample a color. MacLens writes nothing into the file until you save.

- **Tools → Crop** (⌘K) puts a frame on the picture. Drag its handles, then press Return.
- **Tools → Adjust Color…** (⇧⌘E) opens a panel with sliders for light, color and effects, and a set of filters. **Reset All** undoes every change in the panel.
- **Tools → Adjust Size…** sets a new **Width** and **Height** in pixels or percent.
- **Tools → Sample Color** copies the hex value of a color you pick in the picture.

Choose **File → Save** (⌘S) to write your edits into the file, or **Revert to Saved** to drop them. **Edit → Undo** steps back one edit. If you leave an edited picture, MacLens asks whether to save it.

## Saving, exporting and converting

Write a picture in another format, and make it smaller without changing a pixel.

**File → Save As…** writes a copy and opens it, and **Export…** writes a copy and keeps showing the original. Both have a **Format** menu and a **Quality** slider. MacLens writes `.png`, `.jpg`, `.heic`, `.tiff`, `.gif`, `.bmp`, `.webp` and `.jxl`, and `.avif` when your macOS can write it (macOS 13 cannot).

To convert a picture, choose **File → Rename…** and type another picture extension, such as `.png` for a `.jpg` file, then choose **Use .png**. MacLens writes the new file next to the old one and sends the old file to the Trash. You can undo the conversion.

**Tools → Optimize** makes a `.png`, `.gif` or `.jpg` file smaller without changing a single pixel. The original goes to the Trash, and MacLens shows how much space it saved.

## Batch Resize

Resize and convert many pictures at once.

1. Choose **Tools → Batch Resize…**.
2. Add pictures with **Add Files…** or **Add Folder…**.
3. Set **Resize**, then choose a **Format** and a **Quality**.
4. Click **Choose…** next to **Output Folder** to pick where the results go.
5. Click **Start**.

**Thumbnail Sets** also makes smaller copies of each picture, each set in a folder you name. When a result would replace a file, MacLens keeps the old file in a **MacLens Backup** folder inside the output folder. The Dock icon shows the progress.

## Archives and comic books

Read the pictures inside an archive or a comic book without unpacking it by hand.

Open a `.zip`, `.cbz`, `.rar`, `.cbr`, `.7z` or other archive like a picture, and its pages show one by one. **Go → Next Archive** (⌃⌘→) opens the next archive in the same folder. A password-protected archive asks for the **Password**, and MacLens opens those in ZIP format only.

<details>
<summary><b>All archive formats</b>: 20 extensions, including <code>.zip</code>, <code>.cbz</code>, <code>.rar</code> and <code>.7z</code></summary>

`.zip`, `.cbz`, `.rar`, `.cbr`, `.7z`, `.7zip`, `.cb7`, `.tar`, `.cbt`, `.gz`, `.gzip`, `.tgz`, `.bz2`, `.bzip2`, `.tbz`, `.tbz2`, `.xz`, `.txz`, `.iso`, `.cab`

</details>

MacLens unpacks the pages to a temporary folder while you read. See [Your data on this Mac](#your-data-on-this-mac).

## Video

Play videos with Apple’s engine, or download MacLens’s engine for more formats.

MacLens plays a video like a picture. Press Space to play and pause. The controls hold **Volume**, the **Timeline**, **Subtitles**, **Audio** and **Enter Full Screen**.

Choose the engine in **MacLens → Settings… → Video**:

- **Apple’s engine** plays `.mov`, `.mp4`, `.m4v` and the other formats macOS supports.
- **MacLens’s engine** plays every video format, including `.mkv`, `.webm`, `.wmv`, `.avi` and `.flv`. Click **Download** to get it. It is about 38 MB.

<details>
<summary><b>All video formats</b>: 37 extensions, including <code>.mov</code>, <code>.mp4</code>, <code>.mkv</code> and <code>.webm</code></summary>

`.mov`, `.qt`, `.mp4`, `.m4v`, `.3gp`, `.3g2`, `.mpg`, `.mpeg`, `.mpe`, `.m1v`, `.m2v`, `.vob`, `.mts`, `.m2ts`, `.m2t`, `.ts`, `.trp`, `.tod`, `.mod`, `.dv`, `.avi`, `.mkv`, `.mk3d`, `.webm`, `.wmv`, `.asf`, `.flv`, `.f4v`, `.ogv`, `.ogm`, `.rm`, `.rmvb`, `.divx`, `.xvid`, `.mxf`, `.lrv`, `.insv`

MacLens’s engine plays all of them. Apple’s engine plays the ones macOS supports.

</details>

If MacLens’s engine cannot load, MacLens says so and plays videos with Apple’s engine. Read [Privacy](../PRIVACY.md) for what the download and the updates send.

## Animations, Live Photos and slideshows

Play animated pictures and Live Photos, and run a slideshow.

MacLens plays a picture that holds several frames, such as an animated GIF, APNG, WebP or AVIF file. It also opens a `.livp` file, a photo with its MOV clip next to it, and an Android or Google motion photo. A Live Photo shows **LIVE**, and **Play Live Photo** or **Play Motion Photo** plays the clip.

Choose **View → Slideshow** (⇧⌘F) to start a slideshow, and choose it again to stop. **View → Slideshow Interval** sets how long each picture shows. Your display stays awake while the slideshow runs.

## File actions

Rename, duplicate, move, delete, copy and share the picture you are viewing.

The **File** menu holds **Rename…**, **Duplicate**, **Move To…**, **Share** and **Show in Finder**. The **Edit** menu holds **Move to Trash**, **Delete Immediately…** and the copy commands: **Copy** copies the picture, **Copy Image** copies only the image, **Copy as Pathname** copies its path, and **Copy as Base64** copies it as text.

To bring in a picture from an iPhone, an iPad or a scanner, use the import commands macOS adds to the **File** menu. MacLens saves the picture in the open folder.

## Printing and desktop pictures

Print a picture, export it as a PDF, or set it as your wallpaper.

Choose **File → Print…** (⌘P) to print the picture, or **File → Export as PDF…** to save it as a PDF.

Choose **Tools → Set Desktop Picture** for the screen the window is on, or **Set Desktop Picture for All Displays**. **Wallpaper Options** chooses how the picture fills the screen.

## Finder, Shortcuts and Default Viewer

Preview more formats in Finder, run MacLens from Shortcuts, and open your pictures in MacLens.

### Finder previews

MacLens adds Quick Look previews and thumbnails in Finder for formats macOS cannot show itself, such as `.qoi`, `.pcx`, `.xcf`, `.psb` and `.x3f`.

### Shortcuts

MacLens adds four actions to the Shortcuts app: **Open in MacLens**, **Rotate Picture**, **Convert Picture** and **Set Desktop Picture**.

### Default Viewer

To open your pictures in MacLens, open **MacLens → Settings… → Default Viewer** and choose **Open with MacLens** next to a group. MacLens is also in Finder’s **Open With** menu for pictures, folders, archives and videos.

## Your data on this Mac

See what MacLens keeps and writes, and how to remove it. [Privacy](../PRIVACY.md) has the short version.

### What MacLens keeps

- **Settings**: window position, sort order, last folder, keyboard shortcuts, the choices in print and Batch Resize, the recent files list and your favorite folders, in `~/Library/Preferences/com.writronic.maclens.plist`.
- **Open Recent list**: while **Keep a list of recent files** is on, macOS keeps your recent files in its own Open Recent list too, outside the settings.
- **Video engine**: if you download it, in `~/Library/Application Support/MacLens/VideoEngine/`.
- **Desktop pictures**: the ones MacLens makes, in `~/Library/Application Support/com.writronic.maclens/Desktop Pictures/`. MacLens keeps the ten newest.
- **Temporary files**: opened archive pages, motion-photo clips, downloaded or pasted pictures, and Shortcuts files, in your Mac's temporary folder.
- **Thumbnails**: in memory only.

### What MacLens writes into your files

MacLens changes your files only when you ask: when you save, export, convert, optimize, rename, move or delete a picture, or change its rating, fields, tags or location. For a camera RAW file, the rating and fields go into an `.xmp` file next to it.

### Remove it

- **Reset Settings…** in **Settings → General** deletes the settings and the keyboard shortcuts. Your favorite folders and your recent files stay.
- **Clear Menu** in **File → Open Recent** empties the recent files list, in MacLens and in macOS's own Open Recent list.
- **Remove “…” from Favorites** in the **Go** menu removes a favorite folder.
- **Remove…** in **Settings → Video** deletes the video engine.

Moving MacLens to the Trash leaves its data behind. To remove everything:

1. Choose **Clear Menu** in **File → Open Recent**.
2. Quit MacLens.
3. Delete the app. Without Homebrew, drag MacLens from Applications to the Trash. With Homebrew, run `brew uninstall --cask --zap maclens`.
4. Run `defaults delete com.writronic.maclens` in Terminal.
5. Delete `~/Library/Application Support/MacLens/` and `~/Library/Application Support/com.writronic.maclens/`.

## Related

- [Troubleshooting and FAQ](troubleshooting.md)
- [Privacy](../PRIVACY.md)
