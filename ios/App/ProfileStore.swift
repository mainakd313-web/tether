// Tether for iPhone. The wearer's profile (Fit3Kit's UserProfile) and its picture, kept on this iPhone: the
// profile in the app's settings, the picture as a small JPEG in Application Support. Both are copied into the
// backups the person turns on, and the profile is printed in a doctor's report they share. Nothing here goes to
// the band.
import Fit3Kit
import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    /// Saved as it changes.
    @Published var profile: UserProfile {
        didSet {
            guard profile != oldValue else { return }
            save()
        }
    }
    @Published private(set) var photo: UIImage?

    private static let key = "profile.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(UserProfile.self, from: data) {
            profile = saved.cleaned(now: Date())
        } else {
            profile = UserProfile()
        }
        photo = Self.photoURL.flatMap { try? Data(contentsOf: $0) }.flatMap { UIImage(data: $0) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(profile) else { return }
        defaults.set(data, forKey: Self.key)
    }

    // MARK: The picture

    /// Takes a picture the person chose: checks that it really is an image of a kind Tether expects and of a
    /// sane size, shrinks it to at most 600 pixels across and saves it as a new JPEG. The new file keeps
    /// nothing of the original but its pixels, so no location or other details from the camera come along.
    /// False when the picture can't be used.
    func setPhoto(_ data: Data) async -> Bool {
        let prepared = await Task.detached(priority: .userInitiated) { ProfileStore.prepare(data) }.value
        guard let prepared, let image = UIImage(data: prepared), let url = Self.photoURL else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try prepared.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return false
        }
        photo = image
        return true
    }

    func removePhoto() {
        if let url = Self.photoURL { try? FileManager.default.removeItem(at: url) }
        photo = nil
    }

    /// Back to an empty profile, without its picture.
    func clear() {
        profile = UserProfile()
        removePhoto()
    }

    nonisolated static let allowedTypes: Set<String> = Set(
        [UTType.jpeg, .png, .heic, .heif, .webP, .tiff, .gif].map(\.identifier))
    nonisolated static let maxBytes = 50_000_000
    nonisolated static let maxPixels = 150_000_000
    nonisolated static let side = 600

    /// The picture as a fresh JPEG at most `side` pixels across, or nil when it isn't an image of an allowed
    /// type and size. ImageIO reads the size from the file's header first and makes the small copy without
    /// decoding the whole picture, so a huge or odd file can't use up the memory.
    nonisolated static func prepare(_ data: Data) -> Data? {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData,
                                                       [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source) as String?, allowedTypes.contains(type),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= maxPixels / height else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: small).jpegData(compressionQuality: 0.85)
    }

    nonisolated static var photoURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Profile", isDirectory: true)
            .appendingPathComponent("photo.jpg")
    }
}
