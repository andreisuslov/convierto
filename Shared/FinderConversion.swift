import Foundation
import UniformTypeIdentifiers

/// Shared by the app and its Finder extension: the conversions the Finder menu
/// offers, and the `convierto://convert` URL the extension uses to hand a
/// request to the app.
///
/// This file must stay extension-safe (Foundation and UniformTypeIdentifiers only).
enum FinderConversion {
    static let urlScheme = "convierto"
    static let urlHost = "convert"
    static let maxFilesPerRequest = 500

    enum Category: CaseIterable {
        case image, pdf, video, audio
    }

    struct Target: Equatable {
        let title: String
        let type: UTType
        let fileExtension: String
        let inputs: Set<Category>
    }

    /// Menu order. A menu item's tag is its index in this array, so append new
    /// formats at the end to keep tags stable.
    ///
    /// Only conversions that produce correct files are listed. Not yet offered:
    /// video → WAV/AIFF and audio → AIFF (the converters currently write AAC data
    /// under those extensions, or fail), and MP3 and WebP output (untested here;
    /// open issues report failures).
    static let targets: [Target] = [
        Target(title: "JPEG", type: .jpeg, fileExtension: "jpg", inputs: [.image, .pdf]),
        Target(title: "PNG", type: .png, fileExtension: "png", inputs: [.image, .pdf]),
        Target(title: "HEIC", type: .heic, fileExtension: "heic", inputs: [.image]),
        Target(title: "TIFF", type: .tiff, fileExtension: "tiff", inputs: [.image, .pdf]),
        Target(title: "GIF", type: .gif, fileExtension: "gif", inputs: [.image]),
        Target(title: "BMP", type: .bmp, fileExtension: "bmp", inputs: [.image]),
        Target(title: "PDF", type: .pdf, fileExtension: "pdf", inputs: [.image]),
        Target(title: "MP4", type: .mpeg4Movie, fileExtension: "mp4", inputs: [.video]),
        Target(title: "MOV", type: .quickTimeMovie, fileExtension: "mov", inputs: [.video]),
        Target(title: "M4A", type: UTType("public.mpeg-4-audio")!, fileExtension: "m4a", inputs: [.video, .audio]),
        Target(title: "WAV", type: .wav, fileExtension: "wav", inputs: [.audio]),
    ]

    static func target(for type: UTType) -> Target? {
        targets.first { $0.type == type }
    }

    static func category(of type: UTType) -> Category? {
        // Order matters: some audio types (M4A) also conform to MPEG-4, which is a movie type.
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .movie) { return .video }
        return nil
    }

    /// Type from the file name alone, so the sandboxed extension never has to read the file.
    static func type(ofFile url: URL) -> UTType? {
        guard !url.hasDirectoryPath, !url.pathExtension.isEmpty else { return nil }
        return UTType(filenameExtension: url.pathExtension)
    }

    /// Formats every one of `files` can be converted to, excluding each file's own format.
    static func targets(forFiles files: [URL]) -> [Target] {
        let types = files.map(type(ofFile:))
        guard !types.isEmpty, !types.contains(nil) else { return [] }
        let inputTypes = types.compactMap { $0 }
        let categories = inputTypes.map(category(of:))
        guard !categories.contains(nil) else { return [] }
        let needed = Set(categories.compactMap { $0 })
        return targets.filter { target in
            needed.isSubset(of: target.inputs)
                && !inputTypes.allSatisfy { $0.conforms(to: target.type) }
        }
    }

    struct Request: Equatable {
        let target: UTType
        let files: [URL]

        init(target: UTType, files: [URL]) {
            self.target = target
            self.files = files
        }

        /// Parses a `convierto://convert?to=<type identifier>&file=<path>&file=…` URL.
        /// Returns nil for anything else, including formats the Finder menu doesn't offer.
        init?(url: URL) {
            guard url.scheme == FinderConversion.urlScheme,
                  url.host == FinderConversion.urlHost,
                  let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                  let identifier = items.first(where: { $0.name == "to" })?.value,
                  let target = FinderConversion.targets.first(where: { $0.type.identifier == identifier })
            else { return nil }

            let paths = items.filter { $0.name == "file" }.compactMap(\.value)
            guard !paths.isEmpty,
                  paths.count <= FinderConversion.maxFilesPerRequest,
                  paths.allSatisfy({ $0.hasPrefix("/") })
            else { return nil }

            self.target = target.type
            self.files = paths.map { URL(fileURLWithPath: $0) }
        }

        var url: URL? {
            var components = URLComponents()
            components.scheme = FinderConversion.urlScheme
            components.host = FinderConversion.urlHost
            components.queryItems = [URLQueryItem(name: "to", value: target.identifier)]
                + files.map { URLQueryItem(name: "file", value: $0.path) }
            return components.url
        }
    }
}
