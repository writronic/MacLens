# Troubleshooting and FAQ

Fix a picture that will not open or a video that will not play, and read answers to common questions.

## MacLens can’t open a picture

MacLens names the cause in a line under the message. Look up the line:

| Line | What to do |
|---|---|
| *The file may have been moved or deleted.* | Put the file back, or open it again with **File → Open…**. |
| *The file is empty.* | Copy the file again from where it came from. |
| *You don’t have permission to view it.* | Change the file's permissions in Finder, then choose **File → Reload**. |
| *It uses a file format that MacLens doesn’t recognize.* | See [Getting started](README.md#getting-started) for the formats MacLens opens. |
| *The file is damaged.* | Get the file again from where it came from. |
| *The image is too large to open.* | MacLens cannot open an image of that size. |

## A folder shows No Images

A message that ends *has no images MacLens can open.* means the folder holds no file MacLens opens. If the pictures are in folders inside it, choose **View → Include Subfolders**. See [Moving through a folder](README.md#moving-through-a-folder).

## MacLens can’t open a folder or show the other images in it

If only the picture you opened shows, and the title reads *1 of 1*, check that **Settings → Navigation → Show all images in the folder** is on. Turning it on does not change a window that is open, so open the picture again. See [Sort and subfolders](README.md#sort-and-subfolders).

The message *The folder may have been moved or deleted.* or *MacLens can’t read the folder’s contents.* means MacLens cannot list the folder. Check that the folder is still there and that you can open it in Finder.

## A video does not play

*Unable to Play Video* means Apple’s engine cannot play the file. MacLens’s engine plays every video format, including MKV, WebM, WMV, AVI and FLV. Choose **Video Engine Settings…** under the message, then **Download** under **MacLens’s engine**. If the message says *MacLens’s engine could not load. You can fix this in Settings.*, open the same settings and read the line under **MacLens’s engine**. The buttons under the message also open the video in another app. See [Video](README.md#video).

## MacLens’s engine does not download or install

Read the line under **MacLens’s engine** in **MacLens → Settings… → Video**:

| Line | What to do |
|---|---|
| *MacLens can’t reach GitHub. Check your connection and try again.* | Check your connection, then choose **Download** again. |
| *MacLens’s engine isn’t available yet. Try again later.* | Try again later. |
| *This engine needs a newer version of macOS.* | Update macOS, or keep using Apple’s engine. |
| *There isn’t enough space on this Mac.* | Free some space, then choose **Download** again. |
| *The download stopped. Try again.* or *The download is damaged. Try again.* | Choose **Download** again. |
| *MacLens could not verify the engine, so it was not installed.* | MacLens installs only an engine signed by Writronic. Choose **Download** again later. |
| *MacLens’s engine is damaged. Download it again.* | Choose **Download** again. |
| *MacLens could not restart. Quit MacLens and open it again.* | Quit MacLens and open it again. |

## An archive does not open

- *MacLens can open password-protected archives in ZIP format only.* A password-protected `.rar` or `.7z` file does not open in MacLens.
- *The password is incorrect. Try again.* Type the password again.
- *Unable to open damaged archive* followed by the archive's name means the archive is damaged. Get the archive again from where it came from.

See [Archives and comic books](README.md#archives-and-comic-books).

## A rating or a field does not save

*Couldn’t save the change to* followed by the file's name comes with one cause:

| Line | What to do |
|---|---|
| *The file is locked.* | Unlock the file in Finder. |
| *The disk is read-only.* | Move the picture to a disk you can write to. |
| *You don’t have permission to change this file.* | Change the file's permissions in Finder. |
| *The file is no longer there.* | Put the file back. |
| *The disk is full.* | Free some space. |
| *Another app is using the file. Try again later.* | Close the other app, then try again. |
| *This format can’t store this change.* | Use a format that can hold it. See [Inspector](README.md#inspector). |

## MacLens asks to save anyway

*The changes made by the other application will be lost if you save. Save anyway?* means another app changed the file while you edited it. Choose **Save Anyway** to replace the other app's changes, or choose **Cancel** and save a copy with **Save As…**.

## Optimize does nothing

Optimize works with PNG, GIF and JPEG images only. If a file is already as small as it can be, MacLens says the file *is already as small as it can be.* See [Saving, exporting and converting](README.md#saving-exporting-and-converting).

## The Convert Picture action says my Mac can’t write a format

*This Mac can’t write* followed by a format name *files.* means your Mac cannot write that format. Choose another format in the action.

## How do I make MacLens open my pictures?

Open **MacLens → Settings… → Default Viewer** and choose **Open with MacLens** next to a group. See [Finder, Shortcuts and Default Viewer](README.md#finder-shortcuts-and-default-viewer).

## How do I update MacLens?

Choose **MacLens → Check for Updates…**. To check on its own, turn on **Automatically check for updates** in **MacLens → Settings… → General**.

## How do I change the language?

Choose a language in **MacLens → Settings… → General → Language**. MacLens asks **Restart MacLens?** The change takes effect after you choose **Restart Now**, or after you quit and open MacLens again.

## How do I change a key?

Open **MacLens → Settings… → Keyboard Shortcuts**.

## How do I remove MacLens completely, or start clean?

To start clean, choose **Reset Settings…** in **MacLens → Settings… → General**. It keeps your favorite folders and your recent files. To remove MacLens, move it to the Trash, then delete the folders it leaves behind. See [Your data on this Mac](README.md#your-data-on-this-mac).

## Related

- [Getting started](README.md#getting-started)
- [Viewing pictures](README.md#viewing-pictures)
- [Video](README.md#video)
- [Your data on this Mac](README.md#your-data-on-this-mac)
- [Privacy](../PRIVACY.md)
