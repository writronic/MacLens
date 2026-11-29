import CoreGraphics
import Foundation
import MacLensInterface

nonisolated struct PreviewPictureEditor: PictureEditing {
    func writableFormats() -> [PictureFormat] {
        [.png, .jpeg]
    }

    func render(_ picture: CGImage, sourceSize: CGSize, edit: PictureEdit) async throws -> CGImage {
        picture
    }

    func save(_ source: PictureSource, edit: PictureEdit, as format: PictureFormat, quality: Double, to destination: URL) async throws -> SavedPicture {
        SavedPicture(url: destination, backup: nil)
    }

    func optimize(_ url: URL) async throws -> SavedPicture? {
        nil
    }

    func swapBack(_ saved: SavedPicture) async throws {}

    func discardBackups() {}
}
