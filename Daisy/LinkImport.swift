// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LinkImport.swift
//  Daisy
//
//  «Import from link» (Egor, 30.11.2026): a public Google Drive, Yandex
//  Disk or Dropbox link, or a direct https link to an audio or video
//  file, becomes exactly what a dropped file becomes. This file is the
//  part before the drop: read the link, download the file to this Mac,
//  check what it really is, name it. The import dialog
//  (AudioImportSheet) then hands the local file to the same
//  `AudioImporter` pipeline, with the same model, language and Library
//  entry, and deletes the download afterwards.
//
//  Local-first: the file comes straight from the service the link points
//  to. Nothing goes to a Daisy server, no cookies are kept or sent, no
//  credentials are ever offered, https only (redirects included).
//
//  Video sites (YouTube and the like) are refused by name: their terms
//  forbid downloading, so Daisy doesn't.
//

import Foundation
import os

// MARK: - The link

/// A link the person gave, read into what Daisy will fetch. Built by
/// `LinkResolver.classify` without touching the network.
nonisolated struct LinkImportSource: Sendable, Equatable {
    enum Kind: Sendable, Equatable {
        /// `drive.google.com/file/d/<id>/…`, `open?id=<id>`, `uc?id=<id>`.
        /// `resourceKey` is the `resourcekey=` older shared files need to
        /// open for anyone with the link.
        case googleDrive(fileID: String, resourceKey: String?)
        /// A public Yandex Disk link; `path` is a file inside a shared
        /// folder (`/d/<key>/sub/file.mp4`), nil for the link itself.
        case yandexDisk(publicKey: String, path: String?)
        case dropbox
        case direct
    }

    let kind: Kind
    /// The link as given (trimmed): kept as the import's source, the way
    /// a dropped file keeps its path.
    let original: URL
    /// What to request first. Yandex Disk has none until its public API
    /// hands out a download address (`LinkDownloader`).
    let downloadURL: URL?

    /// The link as kept with the recording (`import.json`, the
    /// transcript's `daisy_import_source`): enough to find the file again,
    /// no more. Never a fragment; a direct link keeps https + host + path
    /// (a query is where signed URLs keep their tokens), Dropbox keeps
    /// only `rlkey`, Drive is rebuilt as `/file/d/<id>/view` with its
    /// `resourcekey`, Yandex Disk is its public link.
    var storedLink: String {
        func build(host: String, path: String, query: [URLQueryItem]) -> String {
            var c = URLComponents()
            c.scheme = "https"
            c.host = host
            c.percentEncodedPath = path
            if !query.isEmpty { c.queryItems = query }
            return c.string ?? "https://\(host)\(path)"
        }
        let host = original.host?.lowercased() ?? ""
        let path = URLComponents(url: original, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? original.path
        switch kind {
        case .googleDrive(let id, let key):
            return build(host: "drive.google.com", path: "/file/d/\(id)/view",
                         query: key.map { [URLQueryItem(name: "resourcekey", value: $0)] } ?? [])
        case .yandexDisk(let publicKey, let filePath):
            var link = publicKey
            if let hash = link.firstIndex(of: "#") { link = String(link[..<hash]) }
            if let filePath, var c = URLComponents(string: link) {
                c.path += filePath
                link = c.string ?? link
            }
            return link
        case .dropbox:
            let rlkey = LinkResolver.queryItems(original)["rlkey"]
            return build(host: host, path: path, query: rlkey.map { [URLQueryItem(name: "rlkey", value: $0)] } ?? [])
        case .direct:
            return build(host: host, path: path, query: [])
        }
    }

    /// "Google Drive", "Yandex Disk", "Dropbox", or the site's host.
    var serviceName: String {
        switch kind {
        case .googleDrive: return "Google Drive"
        case .yandexDisk: return String(localized: "Yandex Disk")
        case .dropbox: return "Dropbox"
        case .direct:
            let host = original.host?.lowercased() ?? ""
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
    }
}

// MARK: - What can go wrong, in words the person can act on

nonisolated enum LinkImportError: LocalizedError, Equatable {
    case notALink
    case notSecure
    case credentialsInLink
    case videoSite(String)
    case folder(String)
    case privateLink(String)
    case unrecognizedLink(String)
    case documentLink(String)
    case webPage
    case busy(String)
    case notMedia
    case containerUnsupported(String)
    case tooLarge(Int64)
    /// The bytes the download needs, the reserve included; nil when the
    /// file's size isn't known (no Content-Length, or the disk filled up).
    case notEnoughSpace(Int64?)
    case httpStatus(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notALink:
            return String(localized: "This doesn't look like a link. Copy the whole address, starting with https://")
        case .notSecure:
            return String(localized: "Daisy downloads only over https. Copy the link that starts with https://")
        case .credentialsInLink:
            return String(localized: "Links with a login or password in them aren't supported. Download the file and drag it into the Library")
        case .videoSite(let site):
            return String(localized: "Daisy doesn't download from video sites such as \(site). If you have the file, drag it into the Library")
        case .folder(let service):
            return String(localized: "This is a link to a folder in \(service). Open the file itself, copy its link and paste it here")
        case .privateLink(let service):
            return String(localized: "\(service) didn't give the file. Turn on access for anyone with the link, or download the file and drag it into the Library")
        case .unrecognizedLink(let service):
            return String(localized: "Daisy doesn't recognize this \(service) link. Copy the file's own link with Share → Copy link")
        case .documentLink(let service):
            return String(localized: "This is a \(service) document, not an audio or video file")
        case .webPage:
            return String(localized: "This link opens a web page, not a file. Copy a direct link to the file, or download it and drag it into the Library")
        case .busy(let service):
            return String(localized: "\(service) isn't giving this file right now, often because it was downloaded many times. Try again later, or download it and drag it into the Library")
        case .notMedia:
            return String(localized: "The file at this link isn't audio or video Daisy can import")
        case .containerUnsupported(let name):
            return AudioImportError.containerUnsupported(name).errorDescription
        case .tooLarge(let limit):
            return String(localized: "The file is larger than \(LinkDownloader.bytes(limit)). Download it and drag it into the Library")
        case .notEnoughSpace(let needed?):
            return String(localized: "Not enough free space on this Mac to download the file: it needs about \(LinkDownloader.bytes(needed))")
        case .notEnoughSpace(nil):
            return String(localized: "Not enough free space on this Mac to finish the download. Free up some space and try again")
        case .httpStatus(let code, let service):
            return String(localized: "\(service) answered with error \(code). Try again later")
        case .network(let reason):
            return String(localized: "The download stopped: \(reason)")
        }
    }
}

// MARK: - Reading a link (no network)

nonisolated enum LinkResolver {
    /// Sites whose terms forbid downloading their videos. Matched on the
    /// host and its subdomains.
    static let videoSites: [String] = [
        "youtube.com", "youtu.be", "youtube-nocookie.com", "vimeo.com",
        "rutube.ru", "vk.com", "vk.ru", "vkvideo.ru", "ok.ru", "dzen.ru",
        "tiktok.com", "instagram.com", "facebook.com", "fb.watch",
        "twitch.tv", "dailymotion.com", "x.com", "twitter.com",
        "loom.com", "kinescope.io", "bilibili.com", "coub.com",
    ]

    /// A pasted link → what to download, or why not. Accepts a bare
    /// `drive.google.com/…` without the scheme; refuses `http://`.
    static func classify(_ text: String) throws -> LinkImportSource {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">") {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else {
            throw LinkImportError.notALink
        }
        if !trimmed.contains("://") {
            // "drive.google.com/file/d/…" copied from the address bar
            // without its scheme.
            guard trimmed.contains("."), !trimmed.hasPrefix("/") else { throw LinkImportError.notALink }
            trimmed = "https://" + trimmed
        }
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              let rawHost = url.host, !rawHost.isEmpty else {
            throw LinkImportError.notALink
        }
        if scheme == "http" { throw LinkImportError.notSecure }
        guard scheme == "https" else { throw LinkImportError.notALink }
        if url.user != nil || url.password != nil { throw LinkImportError.credentialsInLink }
        let host = rawHost.lowercased()

        if let site = videoSites.first(where: { host == $0 || host.hasSuffix("." + $0) }) {
            throw LinkImportError.videoSite(videoSiteName(site))
        }
        if host == "drive.google.com" || host == "docs.google.com" || host == "drive.usercontent.google.com" {
            return try googleDrive(url, host: host)
        }
        if isYandexDisk(host) {
            return try yandexDisk(url, host: host)
        }
        if ["dropbox.com", "www.dropbox.com", "dl.dropbox.com", "dl.dropboxusercontent.com"].contains(host) {
            return try dropbox(url, host: host)
        }
        return LinkImportSource(kind: .direct, original: url, downloadURL: url)
    }

    private static func videoSiteName(_ domain: String) -> String {
        switch domain {
        case "youtube.com", "youtu.be", "youtube-nocookie.com": return "YouTube"
        case "vimeo.com": return "Vimeo"
        case "rutube.ru": return "Rutube"
        case "vk.com", "vk.ru", "vkvideo.ru": return "VK"
        case "tiktok.com": return "TikTok"
        case "instagram.com": return "Instagram"
        case "facebook.com", "fb.watch": return "Facebook"
        case "twitch.tv": return "Twitch"
        case "x.com", "twitter.com": return "X"
        case "loom.com": return "Loom"
        default: return domain
        }
    }

    // MARK: Google Drive

    private static func googleDrive(_ url: URL, host: String) throws -> LinkImportSource {
        let parts = url.pathComponents.filter { $0 != "/" }
        let query = queryItems(url)
        let service = "Google Drive"
        if parts.contains("folders") {
            throw LinkImportError.folder(service)
        }
        if host == "docs.google.com",
           let first = parts.first, ["document", "spreadsheets", "presentation", "forms", "drawings"].contains(first) {
            throw LinkImportError.documentLink(service)
        }
        var id: String?
        if let i = parts.firstIndex(of: "d"), i > 0, parts[i - 1] == "file", i + 1 < parts.count {
            id = parts[i + 1]                      // /file/d/<id>/view
        } else if ["open", "uc", "download"].contains(parts.last ?? "") {
            id = query["id"]                       // /open?id=, /uc?id=, usercontent /download?id=
        }
        guard let fileID = id, isDriveID(fileID) else {
            throw LinkImportError.unrecognizedLink(service)
        }
        var c = URLComponents()
        c.scheme = "https"
        c.host = "drive.google.com"
        c.path = "/uc"
        let resourceKey = query["resourcekey"].flatMap { $0.isEmpty ? nil : $0 }
        var items = [URLQueryItem(name: "export", value: "download"), URLQueryItem(name: "id", value: fileID)]
        if let resourceKey { items.append(URLQueryItem(name: "resourcekey", value: resourceKey)) }
        c.queryItems = items
        return LinkImportSource(kind: .googleDrive(fileID: fileID, resourceKey: resourceKey), original: url, downloadURL: c.url)
    }

    static func isDriveID(_ s: String) -> Bool {
        s.count >= 10 && s.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) && $0.isASCII || $0 == "-" || $0 == "_" }
    }

    // MARK: Yandex Disk

    static func isYandexDisk(_ host: String) -> Bool {
        if host == "yadi.sk" || host.hasSuffix(".yadi.sk") { return true }
        let labels = host.split(separator: ".")
        return labels.first == "disk" && labels.contains("yandex")
    }

    private static func yandexDisk(_ url: URL, host: String) throws -> LinkImportSource {
        let service = String(localized: "Yandex Disk")
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let first = parts.first else { throw LinkImportError.unrecognizedLink(service) }
        let publicKey: String
        var path: String?
        if host == "yadi.sk" || host.hasSuffix(".yadi.sk") {
            // yadi.sk/d/<key>, yadi.sk/i/<key>: the link is its own key.
            guard parts.count >= 2 || first.count > 4 else { throw LinkImportError.unrecognizedLink(service) }
            publicKey = "https://\(host)" + url.path
        } else if first == "d" || first == "i" {
            guard parts.count >= 2 else { throw LinkImportError.unrecognizedLink(service) }
            publicKey = "https://\(host)/\(first)/\(parts[1])"
            if parts.count > 2 { path = "/" + parts[2...].joined(separator: "/") }
        } else if first == "public" {
            // disk.yandex.ru/public?hash=… — the API takes the link whole.
            guard queryItems(url)["hash"] != nil else { throw LinkImportError.unrecognizedLink(service) }
            publicKey = url.absoluteString
        } else if first == "client" {
            // The owner's own view of their Disk: not shared yet.
            throw LinkImportError.privateLink(service)
        } else {
            throw LinkImportError.unrecognizedLink(service)
        }
        return LinkImportSource(kind: .yandexDisk(publicKey: publicKey, path: path), original: url, downloadURL: nil)
    }

    // MARK: Dropbox

    private static func dropbox(_ url: URL, host: String) throws -> LinkImportSource {
        let parts = url.pathComponents.filter { $0 != "/" }
        if host == "dl.dropboxusercontent.com" || host == "dl.dropbox.com" {
            return LinkImportSource(kind: .dropbox, original: url, downloadURL: url)
        }
        let first = parts.first ?? ""
        if first == "sh" || (first == "scl" && parts.dropFirst().first == "fo") {
            throw LinkImportError.folder("Dropbox")
        }
        if first == "home" || first == "preview" || first == "work" {
            // The owner's own view, not a shared link.
            throw LinkImportError.privateLink("Dropbox")
        }
        guard first == "s" || (first == "scl" && parts.dropFirst().first == "fi") else {
            throw LinkImportError.unrecognizedLink("Dropbox")
        }
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw LinkImportError.unrecognizedLink("Dropbox")
        }
        c.host = "www.dropbox.com"
        c.fragment = nil
        var items = (c.queryItems ?? []).filter { $0.name != "dl" && $0.name != "raw" }
        items.append(URLQueryItem(name: "dl", value: "1"))
        c.queryItems = items
        return LinkImportSource(kind: .dropbox, original: url, downloadURL: c.url)
    }

    static func queryItems(_ url: URL) -> [String: String] {
        var out: [String: String] = [:]
        for item in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] {
            if let value = item.value, out[item.name] == nil { out[item.name] = value }
        }
        return out
    }
}

// MARK: - What the bytes say

/// The file's real type from its first bytes — the extension and the
/// Content-Type a server sends are only hints.
nonisolated enum MediaSniffer {
    enum Kind: Equatable, Sendable {
        /// Importable; `ext` is one of `AudioImporter.supportedExtensions`.
        case media(ext: String)
        /// A container people have and macOS can't open (webm, mkv, ogg…).
        case unreadable(ext: String)
        /// An HTML or XML page — a sign-in, an error, a confirmation.
        case html
        case unknown
    }

    static let headerLength = 4096

    static func sniff(_ data: Data, nameHint: String? = nil) -> Kind {
        let b = [UInt8](data.prefix(headerLength))
        let hint = (nameHint as NSString?)?.pathExtension.lowercased() ?? ""
        func ascii(_ range: Range<Int>) -> String? {
            guard range.upperBound <= b.count else { return nil }
            return String(bytes: b[range], encoding: .isoLatin1)
        }

        if looksLikeMarkup(b) { return .html }
        guard b.count >= 4 else { return .unknown }

        // ISO base media (mp4, m4a, mov, m4v, 3gp): size, "ftyp", brand.
        if ascii(4..<8) == "ftyp", let brand = ascii(8..<12) {
            switch brand {
            // HEIF / AVIF photos share the ISO box layout; they are images.
            case "heic", "heix", "heim", "heis", "hevc", "hevx", "mif1", "msf1", "avif", "avis":
                return .unknown
            case "M4A ", "M4B ", "M4P ", "F4A ", "F4B ": return .media(ext: "m4a")
            case "qt  ": return .media(ext: "mov")
            case "M4V ", "M4VH", "M4VP", "F4V ", "F4P ": return .media(ext: "m4v")
            default:
                // isom / mp41 / mp42 / avc1 / 3gp…: the video path reads
                // audio-only files too, so mp4 is safe whatever is inside.
                return .media(ext: ["mov", "m4v"].contains(hint) ? hint : "mp4")
            }
        }
        // Old QuickTime without ftyp: the first atom is moov/mdat/wide/free.
        if let atom = ascii(4..<8), ["moov", "mdat", "wide", "free", "skip"].contains(atom), hint == "mov" {
            return .media(ext: "mov")
        }
        let magic4 = ascii(0..<4)
        if magic4 == "RIFF", let form = ascii(8..<12) {
            if form == "WAVE" { return .media(ext: "wav") }
            if form == "AVI " { return .unreadable(ext: "avi") }
            return .unknown
        }
        if magic4 == "FORM", let form = ascii(8..<12), form == "AIFF" || form == "AIFC" {
            return .media(ext: ["aif", "aiff"].contains(hint) ? hint : "aiff")
        }
        if magic4 == "fLaC" { return .media(ext: "flac") }
        if magic4 == "caff" { return .media(ext: "caf") }
        if magic4 == "OggS" { return .unreadable(ext: hint == "opus" ? "opus" : "ogg") }
        if b[0] == 0x1A, b[1] == 0x45, b[2] == 0xDF, b[3] == 0xA3 {
            let head = String(bytes: b.prefix(64), encoding: .isoLatin1) ?? ""
            return .unreadable(ext: head.contains("webm") ? "webm" : "mkv")
        }
        if b[0] == 0x30, b[1] == 0x26, b[2] == 0xB2, b[3] == 0x75 { return .unreadable(ext: "wmv") }
        if ascii(0..<3) == "FLV" { return .unreadable(ext: "flv") }
        if ascii(0..<3) == "ID3" {
            // A tag first; what follows decides between MP3 and raw AAC.
            if b.count >= 10 {
                let size = (Int(b[6] & 0x7F) << 21) | (Int(b[7] & 0x7F) << 14) | (Int(b[8] & 0x7F) << 7) | Int(b[9] & 0x7F)
                let frame = 10 + size
                if frame + 1 < b.count, isADTS(b[frame], b[frame + 1]) { return .media(ext: "aac") }
            }
            return .media(ext: "mp3")
        }
        if isADTS(b[0], b[1]) { return .media(ext: "aac") }
        if b[0] == 0xFF, b[1] & 0xE0 == 0xE0, b[1] & 0x06 != 0 { return .media(ext: "mp3") }
        return .unknown
    }

    /// ADTS sync: 12 bits set, layer 00 (0xFFF1 / 0xFFF9).
    private static func isADTS(_ b0: UInt8, _ b1: UInt8) -> Bool {
        b0 == 0xFF && b1 & 0xF6 == 0xF0
    }

    private static func looksLikeMarkup(_ bytes: [UInt8]) -> Bool {
        var start = 0
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { start = 3 }
        while start < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[start]) { start += 1 }
        guard start < bytes.count, bytes[start] == UInt8(ascii: "<") else { return false }
        let head = (String(bytes: bytes[start..<min(bytes.count, start + 64)], encoding: .isoLatin1) ?? "").lowercased()
        return ["<!doctype html", "<html", "<head", "<body", "<?xml", "<!--", "<meta", "<script", "<title"].contains { head.hasPrefix($0) }
    }
}

// MARK: - Naming the download

nonisolated enum LinkFileName {
    /// The name a server gives in Content-Disposition: `filename*=` (RFC
    /// 5987, UTF-8) wins over plain `filename=`.
    static func fromContentDisposition(_ header: String?) -> String? {
        guard let header, !header.isEmpty else { return nil }
        var plain: String?
        var extended: String?
        for raw in splitParameters(header) {
            guard let eq = raw.firstIndex(of: "=") else { continue }
            let key = raw[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
            var value = raw[raw.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast()).replacingOccurrences(of: "\\\"", with: "\"")
            }
            if key == "filename*" {
                // charset'lang'percent-encoded
                let pieces = value.components(separatedBy: "'")
                let encoded = pieces.count >= 3 ? pieces[2...].joined(separator: "'") : value
                extended = encoded.removingPercentEncoding
            } else if key == "filename" {
                plain = value
            }
        }
        return [extended, plain].compactMap { $0 }.map(sanitize).first { !$0.isEmpty }
    }

    /// `a; filename="x; y.mp4"` → ["a", "filename=\"x; y.mp4\""].
    private static func splitParameters(_ header: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        for ch in header {
            if ch == "\"" { quoted.toggle() }
            if ch == ";" && !quoted {
                out.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        out.append(current)
        return out
    }

    /// The last path component when it looks like a file name.
    static func fromURL(_ url: URL?) -> String? {
        guard let url else { return nil }
        let last = url.lastPathComponent
        guard !last.isEmpty, last != "/", !(last as NSString).pathExtension.isEmpty else { return nil }
        let name = sanitize(last.removingPercentEncoding ?? last)
        return name.isEmpty ? nil : name
    }

    /// No path separators, control characters or leading dots; at most
    /// 150 characters, the extension kept.
    static func sanitize(_ name: String) -> String {
        var cleaned = String(name.unicodeScalars.map { scalar -> Character in
            if CharacterSet.controlCharacters.contains(scalar) || "/\\:".unicodeScalars.contains(scalar) { return " " }
            return Character(scalar)
        })
        cleaned = cleaned.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        while let first = cleaned.first, first == "." || first.isWhitespace { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > 150 {
            let ext = (cleaned as NSString).pathExtension
            let stem = (cleaned as NSString).deletingPathExtension
            let keep = 150 - (ext.isEmpty ? 0 : ext.count + 1)
            cleaned = String(stem.prefix(max(keep, 1))) + (ext.isEmpty ? "" : "." + ext)
        }
        return cleaned
    }

    /// The name with the extension the bytes call for: "Call.MP4" stays,
    /// "Call.mp4" holding a WAV becomes "Call.wav", "Call 12.11.2026"
    /// becomes "Call 12.11.2026.m4a" (the date is not an extension).
    static func withExtension(_ name: String, sniffed ext: String) -> String {
        let current = (name as NSString).pathExtension.lowercased()
        let stem = (name as NSString).deletingPathExtension
        if current == ext || (["aif", "aiff"].contains(current) && ["aif", "aiff"].contains(ext)) {
            return name
        }
        let mediaLike = AudioImporter.supportedExtensions
            .union(AudioImporter.knownUnreadableExtensions)
            .union(["mpeg", "mpg", "mpga", "3gp", "3g2", "qt", "bin", "part", "download", "tmp", "dat"])
        if mediaLike.contains(current), !stem.isEmpty {
            return stem + "." + ext
        }
        return name + "." + ext
    }
}

// MARK: - The HTTP layer (injected; tests use a fake)

nonisolated protocol LinkHTTPClient: Sendable {
    /// GET `request`, the body written to `destination`. `onProgress`
    /// gets, after every chunk, the response headers, the bytes so far,
    /// the expected total (nil when unknown) and the body's first bytes
    /// (up to `MediaSniffer.headerLength`); when it throws, the transfer
    /// stops and `fetch` throws that error. Never sends cookies or
    /// credentials and refuses a redirect off https
    /// (`LinkImportError.notSecure`).
    func fetch(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (HTTPURLResponse, Int64, Int64?, Data) throws -> Void
    ) async throws -> HTTPURLResponse
}

nonisolated struct LinkDownloadProgress: Sendable, Equatable {
    var received: Int64
    var expected: Int64?
}

nonisolated struct LinkDownloadResult: Sendable, Equatable {
    /// The downloaded file, named and with the extension its bytes call for.
    let fileURL: URL
    /// The private folder holding it; removed once imported or abandoned.
    let directory: URL
    let source: LinkImportSource

    func discard() {
        try? FileManager.default.removeItem(at: directory)
    }
}

// MARK: - Whose download is it

/// Where downloads wait for their import. `$TMPDIR` is shared by every
/// Daisy process of this user — a second build, the test host — so each
/// process downloads into a folder of its own, `<root>/<name>/`, and holds
/// `<root>/<name>.lock` locked (`flock`, taken in the same `open` that
/// creates it) for as long as it runs. The system lets go of the lock when
/// the process ends, however it ends, so at launch a lock that can be
/// taken means its owner is gone and its downloads were never imported.
nonisolated enum LinkDownloadFolders {
    static let lockSuffix = ".lock"
    /// A folder with no lock beside it (a lock that failed, an older
    /// build's layout) is left alone until it has been untouched this long.
    static let staleAge: TimeInterval = 24 * 3600

    static var root: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Daisy-LinkImport", isDirectory: true)
    }

    /// This process's claim, made on the first download.
    private static let processOwner = LinkDownloadOwner.claim(in: root)

    /// This process's own folder. Without a lock (it couldn't be taken),
    /// a folder named after the process that others leave for a day.
    static var processFolder: URL {
        processOwner?.folder ?? root.appendingPathComponent("unlocked-\(getpid())", isDirectory: true)
    }

    /// Downloads whose process is gone, removed with their lock; folders
    /// with no lock once untouched for `staleAge`. A live owner's folder
    /// is never touched. Run at launch, off the main thread.
    static func removeAbandoned(in root: URL = root, now: Date = Date(), staleAge: TimeInterval = staleAge) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        let owners = Set(names.map { $0.hasSuffix(lockSuffix) ? String($0.dropLast(lockSuffix.count)) : $0 })
        for name in owners {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            let lock = root.appendingPathComponent(name + lockSuffix)
            switch LinkDownloadOwner.state(ofLock: lock) {
            case .alive:
                continue
            case .gone(let descriptor):
                // Removed while the lock is held, so no other launch
                // takes it for gone at the same time.
                try? fm.removeItem(at: folder)
                unlink(lock.path)
                close(descriptor)
            case .noLock:
                let touched = (try? fm.attributesOfItem(atPath: folder.path)[.modificationDate]) as? Date
                if let touched, now.timeIntervalSince(touched) > staleAge {
                    try? fm.removeItem(at: folder)
                }
            }
        }
    }
}

/// A process's claim on its download folder: the lock stays held until
/// this object goes away — in the app, when the process ends.
nonisolated final class LinkDownloadOwner: Sendable {
    let folder: URL
    let lockFile: URL
    private let descriptor: Int32

    private init(folder: URL, lockFile: URL, descriptor: Int32) {
        self.folder = folder
        self.lockFile = lockFile
        self.descriptor = descriptor
    }

    deinit { close(descriptor) }

    /// Creates `<root>/<name>.lock` and locks it, then the folder; nil
    /// when either can't be made.
    static func claim(in root: URL, name: String = "\(getpid())-\(UUID().uuidString)") -> LinkDownloadOwner? {
        let fm = FileManager.default
        guard (try? fm.createDirectory(at: root, withIntermediateDirectories: true)) != nil else { return nil }
        let lock = root.appendingPathComponent(name + LinkDownloadFolders.lockSuffix)
        // O_EXLOCK locks within this open, but macOS takes the lock just
        // after creating the file, so another launch's cleanup can find the
        // new lock free in between and take it for a gone owner's. Neither
        // outcome loses anything, because the folder isn't made until after
        // this open:
        // • the cleanup still holds the lock when this open tries: the open
        //   fails, the claim returns nil, and this process downloads into
        //   an `unlocked-<pid>` folder instead;
        // • the cleanup already unlinked the lock file when this open locks
        //   it: the folder below is made with no lock beside it.
        // Either way the folder is a lockless one, which every cleanup keeps
        // until it has been untouched for a day.
        // O_CLOEXEC: a helper Daisy starts doesn't inherit the lock and
        // keep the folder alive after Daisy.
        let descriptor = open(lock.path, O_CREAT | O_EXCL | O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return nil }
        let folder = root.appendingPathComponent(name, isDirectory: true)
        guard (try? fm.createDirectory(at: folder, withIntermediateDirectories: false)) != nil else {
            unlink(lock.path)
            close(descriptor)
            return nil
        }
        return LinkDownloadOwner(folder: folder, lockFile: lock, descriptor: descriptor)
    }

    enum LockState {
        case alive
        /// The owner is gone; the lock is now held through this
        /// descriptor, which the caller closes.
        case gone(Int32)
        case noLock
    }

    static func state(ofLock lock: URL) -> LockState {
        let descriptor = open(lock.path, O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 { return .gone(descriptor) }
        // Held (EWOULDBLOCK), or unreadable for a reason that says
        // nothing about its owner: leave it.
        return errno == ENOENT ? .noLock : .alive
    }
}

// MARK: - The download

nonisolated struct LinkDownloader: Sendable {
    private static let log = Logger(subsystem: "app.essazanov.Daisy", category: "LinkImport")

    /// Bigger than any meeting recording people share by link (a 3-hour
    /// 1080p call is ~4 GB). A local file has no limit; past this one
    /// the message says to download it and drag it in.
    /// Decimal, so the message reads "5 GB" (ByteCountFormatter's file
    /// style counts in thousands).
    static let defaultMaxBytes: Int64 = 5_000_000_000
    /// Room left on the disk after the download for the rest of the Mac.
    /// The import itself renames the download into place on the same
    /// volume (AudioImporter `.consume`), so it needs no second copy.
    static let defaultReserveBytes: Int64 = 1_000_000_000
    /// A page (Drive's confirmation, an API answer) is read only this far.
    static let pageLimit: Int64 = 2 * 1024 * 1024

    let http: any LinkHTTPClient
    var maxBytes: Int64 = defaultMaxBytes
    var reserveBytes: Int64 = defaultReserveBytes
    /// Where each download gets its folder; nil is this process's own
    /// folder (`LinkDownloadFolders.processFolder`). Tests set their own.
    var tempRoot: URL?
    /// Free bytes on the volume of a URL; injected by tests.
    var freeSpace: @Sendable (URL) -> Int64? = LinkDownloader.volumeFreeSpace
    /// While the bytes come in, the disk is looked at every this many
    /// bytes (and on the first chunk).
    var spaceCheckInterval: Int64 = 64 * 1024 * 1024

    static let live = LinkDownloader(http: URLSessionLinkHTTPClient())

    /// The folder this downloader's downloads go into.
    var downloadsFolder: URL { tempRoot ?? LinkDownloadFolders.processFolder }

    /// Free bytes for important use on the volume holding `url`. Read
    /// from a new URL every time: a URL keeps the resource values it has
    /// read, and a download asks the same folder again and again.
    static func volumeFreeSpace(_ url: URL) -> Int64? {
        let fresh = URL(fileURLWithPath: url.path, isDirectory: true)
        let values = try? fresh.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    /// nil while the disk still has room for the rest of the download
    /// plus the reserve — the same rule the size check before the
    /// download applies — else the error to stop it with. `expected` nil:
    /// no Content-Length, so only the reserve is checked, and the error
    /// names no figure (the bytes so far plus the reserve would read as
    /// what the whole file needs).
    static func spaceError(free: Int64, received: Int64, expected: Int64?, reserve: Int64) -> LinkImportError? {
        let remaining = expected.map { max(0, $0 - received) } ?? 0
        guard free < remaining + reserve else { return nil }
        return .notEnoughSpace(expected.map { $0 + reserve })
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    /// Download the file a link points to into a private temporary
    /// folder. Off the main actor; cancelled with the calling task (the
    /// transfer stops and the folder is removed). Throws
    /// `LinkImportError` or `CancellationError`.
    @concurrent
    func download(
        _ source: LinkImportSource,
        progress: @escaping @Sendable (LinkDownloadProgress) -> Void
    ) async throws -> LinkDownloadResult {
        let fm = FileManager.default
        let directory = downloadsFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let result = try await perform(source, in: directory, progress: progress)
            try Task.checkCancellation()
            return result
        } catch {
            try? fm.removeItem(at: directory)
            throw Self.normalize(error)
        }
    }

    private func perform(
        _ source: LinkImportSource,
        in directory: URL,
        progress: @escaping @Sendable (LinkDownloadProgress) -> Void
    ) async throws -> LinkDownloadResult {
        let service = source.serviceName
        var nameHint: String?
        var modified: Date?
        var url: URL

        switch source.kind {
        case .yandexDisk(let publicKey, let path):
            let meta = try await yandexMetadata(publicKey: publicKey, path: path, in: directory)
            if meta.type == "dir" { throw LinkImportError.folder(service) }
            if let size = meta.size { try checkSize(expected: size) }
            nameHint = meta.name.map(LinkFileName.sanitize)
            modified = meta.modified
            url = try await yandexDownloadURL(publicKey: publicKey, path: path, in: directory)
        default:
            guard let first = source.downloadURL else { throw LinkImportError.notALink }
            url = first
        }

        let body = directory.appendingPathComponent("download.part")
        var response: HTTPURLResponse
        var attempt = 0
        while true {
            attempt += 1
            response = try await fetchMedia(url, source: source, to: body, progress: progress)
            // The bytes decide, not the Content-Type a server sends.
            guard Self.isPage(head: Self.readHeader(body), response: response) else { break }
            // Drive answers a big file with a "can't scan for viruses"
            // page; its form carries the real download address.
            if case .googleDrive(let id, let key) = source.kind, attempt < 3 {
                let html = Self.readPage(body)
                if let next = Self.driveConfirmURL(html: html, fileID: id, resourceKey: key), next != url {
                    url = next
                    continue
                }
                throw Self.drivePageError(html: html, response: response)
            }
            switch source.kind {
            case .googleDrive, .dropbox, .yandexDisk: throw LinkImportError.privateLink(service)
            case .direct: throw LinkImportError.webPage
            }
        }

        let header = Self.readHeader(body)
        let cdName = LinkFileName.fromContentDisposition(response.value(forHTTPHeaderField: "Content-Disposition"))
        var name = nameHint ?? cdName
        if name == nil {
            switch source.kind {
            case .dropbox, .direct:
                // Dropbox keeps the name in the link: /s/<id>/Call.mp4.
                name = LinkFileName.fromURL(source.original) ?? LinkFileName.fromURL(response.url)
            case .googleDrive, .yandexDisk:
                break
            }
        }
        let baseName = name ?? String(localized: "Recording from \(service)")
        switch MediaSniffer.sniff(header, nameHint: baseName) {
        case .media(let ext):
            let finalName = LinkFileName.withExtension(baseName, sniffed: ext)
            let file = directory.appendingPathComponent(finalName)
            try FileManager.default.moveItem(at: body, to: file)
            if let date = modified ?? Self.lastModified(response) {
                // The recording's date: a file without dates of its own
                // would otherwise land on today (AudioImporter.probeAudio
                // reads creation, then modification).
                try? FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: file.path)
            }
            Self.log.info("Downloaded a \(ext, privacy: .public) file from \(service, privacy: .public)")
            return LinkDownloadResult(fileURL: file, directory: directory, source: source)
        case .unreadable(let ext):
            throw LinkImportError.containerUnsupported(LinkFileName.withExtension(baseName, sniffed: ext))
        case .html:
            throw source.kind == .direct ? LinkImportError.webPage : LinkImportError.privateLink(service)
        case .unknown:
            throw LinkImportError.notMedia
        }
    }

    /// One GET of the file (or of the page standing in for it), with the
    /// size checked from the first headers on and progress reported.
    private func fetchMedia(
        _ url: URL,
        source: LinkImportSource,
        to body: URL,
        progress: @escaping @Sendable (LinkDownloadProgress) -> Void
    ) async throws -> HTTPURLResponse {
        try? FileManager.default.removeItem(at: body)
        let service = source.serviceName
        let maxBytes = maxBytes
        let reserve = reserveBytes
        let freeSpace = freeSpace
        let volume = downloadsFolder
        let interval = spaceCheckInterval
        let gate = OSAllocatedUnfairLock(initialState: (checked: false, lastReported: Int64(-1), lastSpaceCheck: Int64?.none))
        let response = try await http.fetch(Self.request(url), to: body) { response, received, expected, head in
            try Self.checkStatus(response, service: service)
            // A page by its bytes once there are some; the Content-Type
            // counts only before the first bytes arrive. A real video a
            // server calls text/html is not cut off at 2 MB, and an HTML
            // page a server calls video/mp4 is.
            let page = Self.isPage(head: head, response: response)
            let firstCall = gate.withLock { state -> Bool in
                defer { state.checked = true }
                return !state.checked
            }
            if firstCall, !page, let expected {
                if expected > maxBytes { throw LinkImportError.tooLarge(maxBytes) }
                if let free = freeSpace(volume), expected + reserve > free {
                    throw LinkImportError.notEnoughSpace(expected + reserve)
                }
            }
            if page {
                if received > Self.pageLimit { throw LinkImportError.webPage }
                return
            }
            if received > maxBytes { throw LinkImportError.tooLarge(maxBytes) }
            // The disk on the first chunk and every `interval` after: the
            // rest of the file plus the reserve must still fit — all the
            // way through when there is no Content-Length, and when
            // something else fills the disk meanwhile.
            let checkSpace = gate.withLock { state -> Bool in
                if let last = state.lastSpaceCheck, received - last < interval { return false }
                state.lastSpaceCheck = received
                return true
            }
            if checkSpace, let free = freeSpace(volume),
               let error = Self.spaceError(free: free, received: received, expected: expected, reserve: reserve) {
                throw error
            }
            let report = gate.withLock { state -> Bool in
                guard received - state.lastReported >= 256 * 1024 || received == expected else { return false }
                state.lastReported = received
                return true
            }
            if report { progress(LinkDownloadProgress(received: received, expected: expected)) }
        }
        try Self.checkStatus(response, service: service)
        return response
    }

    // MARK: Yandex Disk public API

    private struct YandexMeta: Decodable {
        var type: String?
        var name: String?
        var size: Int64?
        var modifiedRaw: String?
        var modified: Date? {
            guard let modifiedRaw else { return nil }
            return ISO8601DateFormatter().date(from: modifiedRaw)
        }
        enum CodingKeys: String, CodingKey {
            case type, name, size
            case modifiedRaw = "modified"
        }
    }

    private struct YandexLink: Decodable {
        var href: String
    }

    static func yandexAPIURL(_ endpoint: String, publicKey: String, path: String?) -> URL? {
        var c = URLComponents(string: "https://cloud-api.yandex.net/v1/disk/public/resources" + endpoint)
        var items = [URLQueryItem(name: "public_key", value: publicKey)]
        if let path { items.append(URLQueryItem(name: "path", value: path)) }
        c?.queryItems = items
        // `+` in a key must reach the API as %2B, not a space.
        let query = c?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        c?.percentEncodedQuery = query
        return c?.url
    }

    private func yandexMetadata(publicKey: String, path: String?, in directory: URL) async throws -> YandexMeta {
        guard let url = Self.yandexAPIURL("", publicKey: publicKey, path: path) else { throw LinkImportError.notALink }
        let data = try await fetchSmall(url, service: String(localized: "Yandex Disk"), to: directory.appendingPathComponent("meta.json"))
        guard let meta = try? JSONDecoder().decode(YandexMeta.self, from: data) else {
            throw LinkImportError.privateLink(String(localized: "Yandex Disk"))
        }
        return meta
    }

    private func yandexDownloadURL(publicKey: String, path: String?, in directory: URL) async throws -> URL {
        let service = String(localized: "Yandex Disk")
        guard let url = Self.yandexAPIURL("/download", publicKey: publicKey, path: path) else { throw LinkImportError.notALink }
        let data = try await fetchSmall(url, service: service, to: directory.appendingPathComponent("link.json"))
        guard let link = try? JSONDecoder().decode(YandexLink.self, from: data),
              let href = URL(string: link.href) else {
            throw LinkImportError.privateLink(service)
        }
        guard href.scheme?.lowercased() == "https" else { throw LinkImportError.notSecure }
        return href
    }

    /// An API answer: small, read whole, then deleted.
    private func fetchSmall(_ url: URL, service: String, to file: URL) async throws -> Data {
        defer { try? FileManager.default.removeItem(at: file) }
        let response = try await http.fetch(Self.request(url), to: file) { response, received, _, _ in
            try Self.checkStatus(response, service: service)
            if received > Self.pageLimit { throw LinkImportError.webPage }
        }
        try Self.checkStatus(response, service: service)
        return (try? Data(contentsOf: file)) ?? Data()
    }

    // MARK: Pieces

    static func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        request.httpShouldHandleCookies = false
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        return request
    }

    /// 401/403/404/410 → not public (or gone); 429/503 → busy.
    static func checkStatus(_ response: HTTPURLResponse, service: String) throws {
        switch response.statusCode {
        case 200..<300: return
        case 401, 403, 404, 410: throw LinkImportError.privateLink(service)
        case 429, 503: throw LinkImportError.busy(service)
        default: throw LinkImportError.httpStatus(response.statusCode, service)
        }
    }

    /// HTML by its first bytes; only with no bytes yet (or an empty body)
    /// does the Content-Type decide.
    static func isPage(head: Data, response: HTTPURLResponse) -> Bool {
        head.isEmpty ? isPageType(response) : MediaSniffer.sniff(head) == .html
    }

    static func isPageType(_ response: HTTPURLResponse) -> Bool {
        let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        return type.hasPrefix("text/html") || type.hasPrefix("application/xhtml") || type.hasPrefix("application/json")
            || type.hasPrefix("text/xml") || type.hasPrefix("application/xml")
    }

    static func lastModified(_ response: HTTPURLResponse) -> Date? {
        guard let value = response.value(forHTTPHeaderField: "Last-Modified") else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }

    static func readHeader(_ file: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: MediaSniffer.headerLength)) ?? Data()
    }

    static func readPage(_ file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: Int(pageLimit))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The address behind Drive's "Download anyway" button: the
    /// `download-form` (action + hidden inputs) on today's page, a
    /// `confirm=` link on the older one. nil when the page has neither —
    /// then it is a sign-in or an error, not a confirmation.
    static func driveConfirmURL(html: String, fileID: String, resourceKey: String? = nil) -> URL? {
        if let form = firstMatch(#"<form[^>]*id=["']download-form["'][^>]*>([\s\S]*?)</form>"#, in: html, group: 0) {
            let action = firstMatch(#"action=["']([^"']+)["']"#, in: form, group: 1).map(decodeEntities)
                ?? "https://drive.usercontent.google.com/download"
            var items: [URLQueryItem] = []
            let inputs = allMatches(#"<input[^>]*>"#, in: form)
            for input in inputs where input.lowercased().contains("hidden") {
                guard let name = firstMatch(#"name=["']([^"']+)["']"#, in: input, group: 1) else { continue }
                let value = firstMatch(#"value=["']([^"']*)["']"#, in: input, group: 1) ?? ""
                items.append(URLQueryItem(name: decodeEntities(name), value: decodeEntities(value)))
            }
            if var c = URLComponents(string: action), c.scheme?.lowercased() == "https", isGoogleHost(c.host) {
                if !items.contains(where: { $0.name == "id" }) { items.insert(URLQueryItem(name: "id", value: fileID), at: 0) }
                if let resourceKey, !items.contains(where: { $0.name == "resourcekey" }) {
                    items.append(URLQueryItem(name: "resourcekey", value: resourceKey))
                }
                c.queryItems = items
                return c.url
            }
        }
        if let token = firstMatch(#"confirm=([0-9A-Za-z_\-]+)"#, in: html, group: 1) {
            var c = URLComponents(string: "https://drive.usercontent.google.com/download")
            c?.queryItems = [
                URLQueryItem(name: "id", value: fileID),
                URLQueryItem(name: "export", value: "download"),
                URLQueryItem(name: "confirm", value: token),
            ]
            if let resourceKey { c?.queryItems?.append(URLQueryItem(name: "resourcekey", value: resourceKey)) }
            return c?.url
        }
        return nil
    }

    static func drivePageError(html: String, response: HTTPURLResponse) -> LinkImportError {
        let lower = html.lowercased()
        if lower.contains("quota") || lower.contains("too many users") {
            return .busy("Google Drive")
        }
        return .privateLink("Google Drive")
    }

    private static func isGoogleHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "google.com" || host.hasSuffix(".google.com") || host.hasSuffix(".googleusercontent.com")
    }

    private static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x3d;", with: "=")
            .replacingOccurrences(of: "&#61;", with: "=")
    }

    private static func firstMatch(_ pattern: String, in text: String, group: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              let r = Range(match.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    private static func allMatches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private func checkSize(expected: Int64) throws {
        if expected > maxBytes { throw LinkImportError.tooLarge(maxBytes) }
        if let free = freeSpace(downloadsFolder), expected + reserveBytes > free {
            throw LinkImportError.notEnoughSpace(expected + reserveBytes)
        }
    }

    /// URLSession's own errors in the person's words; cancellation stays
    /// cancellation.
    static func normalize(_ error: Error) -> Error {
        if error is LinkImportError || error is CancellationError { return error }
        if let url = error as? URLError {
            if url.code == .cancelled { return CancellationError() }
            if url.code == .appTransportSecurityRequiresSecureConnection { return LinkImportError.notSecure }
            return LinkImportError.network(url.localizedDescription)
        }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain, ns.code == NSURLErrorCancelled { return CancellationError() }
        if (ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError)
            || (ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOSPC)) {
            // The disk filled up: how much the file needs isn't known.
            return LinkImportError.notEnoughSpace(nil)
        }
        return LinkImportError.network(error.localizedDescription)
    }
}

// MARK: - URLSession, without cookies or credentials

/// A data task streaming to the destination file, so every chunk can be
/// counted and the first bytes looked at while the rest comes in.
nonisolated final class URLSessionLinkHTTPClient: LinkHTTPClient {
    /// The session's starting configuration; tests hand in one with a
    /// URLProtocol stub. Cookies, credentials and caching are switched
    /// off on top of whatever it says.
    private let makeConfiguration: @Sendable () -> URLSessionConfiguration

    init(configuration: @escaping @Sendable () -> URLSessionConfiguration = { .ephemeral }) {
        self.makeConfiguration = configuration
    }

    func fetch(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (HTTPURLResponse, Int64, Int64?, Data) throws -> Void
    ) async throws -> HTTPURLResponse {
        try Task.checkCancellation()
        guard request.url?.scheme?.lowercased() == "https" else { throw LinkImportError.notSecure }
        let config = makeConfiguration()
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 6 * 3600
        let delegate = LinkDownloadDelegate(destination: destination, onProgress: onProgress)
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: queue)
        defer { session.finishTasksAndInvalidate() }
        var request = request
        request.httpShouldHandleCookies = false
        let task = session.dataTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.begin(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }
}

nonisolated private final class LinkDownloadDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct State {
        var continuation: CheckedContinuation<HTTPURLResponse, Error>?
        var failure: Error?
        /// The task ended before `begin` (cancelled while still suspended).
        var early: Result<HTTPURLResponse, Error>?
        var file: FileHandle?
        var response: HTTPURLResponse?
        var received: Int64 = 0
        var head = Data()
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let destination: URL
    private let onProgress: @Sendable (HTTPURLResponse, Int64, Int64?, Data) throws -> Void

    init(destination: URL, onProgress: @escaping @Sendable (HTTPURLResponse, Int64, Int64?, Data) throws -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func begin(_ continuation: CheckedContinuation<HTTPURLResponse, Error>) {
        let early = state.withLockUnchecked { s -> Result<HTTPURLResponse, Error>? in
            if s.early == nil { s.continuation = continuation }
            return s.early
        }
        if let early { continuation.resume(with: early) }
    }

    private func fail(_ error: Error) {
        state.withLockUnchecked { if $0.failure == nil { $0.failure = error } }
    }

    // Completion-handler forms on purpose: the async forms of these
    // delegate methods crash Swift 6.4's SILGen in the Objective-C thunk
    // (30.11.2026).
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            fail(URLError(.badServerResponse))
            completionHandler(.cancel)
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let handle = try FileHandle(forWritingTo: destination)
            state.withLockUnchecked {
                try? $0.file?.close()
                $0.file = handle
                $0.response = http
                $0.received = 0
                $0.head = Data()
            }
            completionHandler(.allow)
        } catch {
            fail(error)
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            let (response, received, head) = try state.withLockUnchecked { s -> (HTTPURLResponse?, Int64, Data) in
                try s.file?.write(contentsOf: data)
                s.received += Int64(data.count)
                if s.head.count < MediaSniffer.headerLength {
                    s.head.append(data.prefix(MediaSniffer.headerLength - s.head.count))
                }
                return (s.response, s.received, s.head)
            }
            guard let response else { return }
            let announced = response.expectedContentLength
            try onProgress(response, received, announced > 0 ? announced : nil, head)
        } catch {
            fail(error)
            dataTask.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard request.url?.scheme?.lowercased() == "https" else {
            fail(LinkImportError.notSecure)
            task.cancel()
            completionHandler(nil)
            return
        }
        var request = request
        request.httpShouldHandleCookies = false
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Trust is checked the normal way; a password is never offered,
        // so a protected link ends as 401 → "not public".
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            completionHandler(.rejectProtectionSpace, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let response = task.response as? HTTPURLResponse
        let (continuation, result) = state.withLockUnchecked { s -> (CheckedContinuation<HTTPURLResponse, Error>?, Result<HTTPURLResponse, Error>) in
            try? s.file?.close()
            s.file = nil
            let result: Result<HTTPURLResponse, Error>
            if let failure = s.failure {
                result = .failure(failure)
            } else if let error {
                result = .failure(error)
            } else if let response = s.response ?? response {
                result = .success(response)
            } else {
                result = .failure(URLError(.badServerResponse))
            }
            let continuation = s.continuation
            s.continuation = nil
            s.early = result
            return (continuation, result)
        }
        // An empty body never opened the file; the caller still reads it.
        if case .success = result, !FileManager.default.fileExists(atPath: destination.path) {
            FileManager.default.createFile(atPath: destination.path, contents: nil)
        }
        continuation?.resume(with: result)
    }
}
