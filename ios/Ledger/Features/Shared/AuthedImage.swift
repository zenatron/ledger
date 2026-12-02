import SwiftUI
import UIKit

/// A purchase photo fetched with the bearer token (the server only hands it to
/// members who can see the purchase). Blobs are content-addressed and never
/// change, so they're cached for the life of the process.
struct AuthedImage: View {
    let blobId: String
    var fit = false
    @Environment(Session.self) private var session
    @State private var image: UIImage?

    private static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        ZStack {
            if !fit { Palette.surface2 }
            if let image {
                if fit {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            } else if fit {
                ProgressView().tint(.white)
            }
        }
        .task(id: blobId) {
            if let hit = Self.cache.object(forKey: blobId as NSString) {
                image = hit
                return
            }
            guard let api = session.api, let data = try? await api.data("blobs/\(blobId)"),
                  let img = UIImage(data: data)
            else { return }
            Self.cache.setObject(img, forKey: blobId as NSString)
            image = img
        }
    }
}
