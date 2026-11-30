// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  LinkImportTests.swift
//  DaisyTests
//
//  «Import from link» (LinkImport.swift): every link shape each service
//  hands out, the refusals (video sites, folders, http, pages), the type
//  read from the bytes, the file's name, and the download itself against
//  a fake HTTP layer — no network anywhere here.
//

import AppKit
import Foundation
import os
import Testing
@testable import Daisy

// MARK: - Links

@Suite("Link import: reading links")
struct LinkResolverTests {

    private func source(_ text: String) throws -> LinkImportSource {
        try LinkResolver.classify(text)
    }

    private func error(_ text: String) -> LinkImportError? {
        do {
            _ = try LinkResolver.classify(text)
            return nil
        } catch {
            return error as? LinkImportError
        }
    }

    @Test("Google Drive file links of every shape lead to uc?export=download")
    func googleDrive() throws {
        let id = "1AbCdEfGhIjKlMnOpQrStUvWxYz_-012"
        let shapes = [
            "https://drive.google.com/file/d/\(id)/view?usp=sharing",
            "https://drive.google.com/file/d/\(id)/view",
            "https://drive.google.com/file/d/\(id)",
            "https://drive.google.com/open?id=\(id)",
            "https://drive.google.com/uc?id=\(id)&export=download",
            "https://drive.usercontent.google.com/download?id=\(id)&export=download",
            "https://drive.google.com/u/0/uc?id=\(id)",
            "drive.google.com/file/d/\(id)/view",
            "  https://drive.google.com/file/d/\(id)/view?usp=drive_link \n",
        ]
        for shape in shapes {
            let s = try source(shape)
            #expect(s.kind == .googleDrive(fileID: id, resourceKey: nil), "\(shape)")
            #expect(s.downloadURL?.absoluteString == "https://drive.google.com/uc?export=download&id=\(id)", "\(shape)")
            #expect(s.serviceName == "Google Drive")
        }
    }

    @Test("Google Drive's resourcekey rides into the download address")
    func googleDriveResourceKey() throws {
        let id = "1AbCdEfGhIjKlMnOpQrSt"
        let s = try source("https://drive.google.com/file/d/\(id)/view?usp=sharing&resourcekey=0-Ab_cD")
        #expect(s.kind == .googleDrive(fileID: id, resourceKey: "0-Ab_cD"))
        #expect(s.downloadURL?.absoluteString == "https://drive.google.com/uc?export=download&id=\(id)&resourcekey=0-Ab_cD")
        let open = try source("https://drive.google.com/open?id=\(id)&resourcekey=0-xyz")
        #expect(open.kind == .googleDrive(fileID: id, resourceKey: "0-xyz"))
    }

    @Test("The link kept with the recording holds no tokens")
    func storedLink() throws {
        let id = "1AbCdEfGhIjKlMnOpQrSt"
        #expect(try source("https://drive.google.com/open?id=\(id)&usp=sharing&authuser=2#x").storedLink
                == "https://drive.google.com/file/d/\(id)/view")
        #expect(try source("https://drive.google.com/file/d/\(id)/view?resourcekey=0-k&usp=drive_link").storedLink
                == "https://drive.google.com/file/d/\(id)/view?resourcekey=0-k")
        #expect(try source("https://www.dropbox.com/scl/fi/xyz/Call%20A.m4a?rlkey=r1&st=tok&dl=0#frag").storedLink
                == "https://www.dropbox.com/scl/fi/xyz/Call%20A.m4a?rlkey=r1")
        #expect(try source("https://www.dropbox.com/s/abc/Call.mp4?dl=0").storedLink
                == "https://www.dropbox.com/s/abc/Call.mp4")
        #expect(try source("https://cdn.example.com/rec/a.mp3?X-Amz-Signature=secret&Expires=1#t=10").storedLink
                == "https://cdn.example.com/rec/a.mp3")
        #expect(try source("https://disk.yandex.ru/d/AbCd123XyZ?utm=1#top").storedLink
                == "https://disk.yandex.ru/d/AbCd123XyZ")
        #expect(try source("https://disk.yandex.ru/d/AbCd123XyZ/Calls/Mon.m4a").storedLink
                == "https://disk.yandex.ru/d/AbCd123XyZ/Calls/Mon.m4a")
    }

    @Test("Google Drive folders, documents and odd links are refused with a reason")
    func googleDriveRefusals() {
        #expect(error("https://drive.google.com/drive/folders/1AbCdEfGhIjKlMn") == .folder("Google Drive"))
        #expect(error("https://drive.google.com/drive/u/0/folders/1AbCdEfGhIjKlMn?usp=sharing") == .folder("Google Drive"))
        #expect(error("https://docs.google.com/document/d/1AbCdEfGhIjKlMn/edit") == .documentLink("Google Drive"))
        #expect(error("https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMn/edit") == .documentLink("Google Drive"))
        #expect(error("https://drive.google.com/drive/my-drive") == .unrecognizedLink("Google Drive"))
        #expect(error("https://drive.google.com/open?id=short") == .unrecognizedLink("Google Drive"))
    }

    @Test("Yandex Disk public links go to the public API with their key")
    func yandexDisk() throws {
        let cases: [(String, String, String?)] = [
            ("https://disk.yandex.ru/d/AbCd123XyZ", "https://disk.yandex.ru/d/AbCd123XyZ", nil),
            ("https://disk.yandex.com/d/AbCd123XyZ?x=1", "https://disk.yandex.com/d/AbCd123XyZ", nil),
            ("https://disk.yandex.ru/i/AbCd123XyZ", "https://disk.yandex.ru/i/AbCd123XyZ", nil),
            ("https://disk.360.yandex.ru/d/AbCd123XyZ", "https://disk.360.yandex.ru/d/AbCd123XyZ", nil),
            ("https://yadi.sk/d/AbCd123XyZ", "https://yadi.sk/d/AbCd123XyZ", nil),
            ("https://yadi.sk/i/AbCd123XyZ", "https://yadi.sk/i/AbCd123XyZ", nil),
            ("https://disk.yandex.ru/d/AbCd123XyZ/Calls/Monday.m4a", "https://disk.yandex.ru/d/AbCd123XyZ", "/Calls/Monday.m4a"),
        ]
        for (link, key, path) in cases {
            let s = try source(link)
            #expect(s.kind == .yandexDisk(publicKey: key, path: path), "\(link)")
            #expect(s.downloadURL == nil)
        }
        let api = LinkDownloader.yandexAPIURL("/download", publicKey: "https://disk.yandex.ru/d/Ab+Cd", path: nil)
        #expect(api?.absoluteString == "https://cloud-api.yandex.net/v1/disk/public/resources/download?public_key=https://disk.yandex.ru/d/Ab%2BCd")
    }

    @Test("A Yandex Disk owner's own view is not a public link")
    func yandexRefusals() {
        #expect(error("https://disk.yandex.ru/client/disk/Calls") == .privateLink(String(localized: "Yandex Disk")))
        #expect(error("https://disk.yandex.ru/notes") == .unrecognizedLink(String(localized: "Yandex Disk")))
    }

    @Test("Dropbox file links get dl=1 and keep rlkey")
    func dropbox() throws {
        let old = try source("https://www.dropbox.com/s/abc123/Call%20Monday.mp4?dl=0")
        #expect(old.kind == .dropbox)
        #expect(old.downloadURL?.absoluteString == "https://www.dropbox.com/s/abc123/Call%20Monday.mp4?dl=1")

        let scl = try source("https://www.dropbox.com/scl/fi/xyz789/Call.m4a?rlkey=secret42&st=abc&dl=0")
        let items = URLComponents(url: scl.downloadURL!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "rlkey", value: "secret42")))
        #expect(items.filter { $0.name == "dl" } == [URLQueryItem(name: "dl", value: "1")])
        #expect(scl.downloadURL?.host == "www.dropbox.com")

        let bare = try source("https://dropbox.com/s/abc123/Call.mp3?raw=1")
        #expect(bare.downloadURL?.absoluteString == "https://www.dropbox.com/s/abc123/Call.mp3?dl=1")

        let direct = try source("https://dl.dropboxusercontent.com/s/abc123/Call.mp3")
        #expect(direct.downloadURL == direct.original)
    }

    @Test("Dropbox folders and private views are refused")
    func dropboxRefusals() {
        #expect(error("https://www.dropbox.com/sh/abc123/AAA?dl=0") == .folder("Dropbox"))
        #expect(error("https://www.dropbox.com/scl/fo/abc123/AAA?rlkey=x&dl=0") == .folder("Dropbox"))
        #expect(error("https://www.dropbox.com/home/Calls") == .privateLink("Dropbox"))
        #expect(error("https://www.dropbox.com/pricing") == .unrecognizedLink("Dropbox"))
    }

    @Test("Any other https link is a direct download named after its site")
    func direct() throws {
        let s = try source("https://files.example.com/calls/2026-11-30.mp3")
        #expect(s.kind == .direct)
        #expect(s.downloadURL == s.original)
        #expect(s.serviceName == "files.example.com")
        #expect(try source("https://www.example.org/a.m4a").serviceName == "example.org")
    }

    @Test("Video sites are refused by name, YouTube in every form")
    func videoSites() {
        for link in [
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://youtube.com/watch?v=dQw4w9WgXcQ",
            "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://music.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://youtu.be/dQw4w9WgXcQ",
            "https://www.youtube.com/shorts/dQw4w9WgXcQ",
            "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
            "youtube.com/watch?v=dQw4w9WgXcQ",
        ] {
            #expect(error(link) == .videoSite("YouTube"), "\(link)")
        }
        #expect(error("https://vimeo.com/123456") == .videoSite("Vimeo"))
        #expect(error("https://rutube.ru/video/abc/") == .videoSite("Rutube"))
        #expect(error("https://vk.com/video-1_2") == .videoSite("VK"))
        #expect(error("https://www.loom.com/share/abc") == .videoSite("Loom"))
        // A look-alike host is not the site.
        #expect(error("https://notyoutube.com/a.mp3") == nil)
    }

    @Test("Not a link, http, credentials and other schemes are refused")
    func refusals() {
        #expect(error("") == .notALink)
        #expect(error("hello world") == .notALink)
        #expect(error("meeting notes") == .notALink)
        #expect(error("/Users/me/call.mp3") == .notALink)
        #expect(error("ftp://example.com/a.mp3") == .notALink)
        #expect(error("http://example.com/a.mp3") == .notSecure)
        #expect(error("http://drive.google.com/file/d/1AbCdEfGhIjKlMn/view") == .notSecure)
        #expect(error("https://user:pass@example.com/a.mp3") == .credentialsInLink)
        // Every refusal has words for the person.
        for e: LinkImportError in [.notALink, .notSecure, .videoSite("YouTube"), .folder("Dropbox"), .privateLink("Google Drive"), .webPage, .tooLarge(5), .notEnoughSpace(5), .httpStatus(500, "x"), .containerUnsupported("a.webm")] {
            #expect(!(e.errorDescription ?? "").isEmpty)
        }
    }

    @Test("⌘V on the Library takes one http(s) link and nothing else")
    func pasteText() {
        #expect(LibraryPaste.link(in: " https://drive.google.com/file/d/x/view \n") == "https://drive.google.com/file/d/x/view")
        #expect(LibraryPaste.link(in: "HTTP://example.com/a.mp3") == "HTTP://example.com/a.mp3")
        #expect(LibraryPaste.link(in: "see https://example.com/a.mp3") == nil)
        #expect(LibraryPaste.link(in: "https://a.com/1 https://b.com/2") == nil)
        #expect(LibraryPaste.link(in: "just some text") == nil)
    }
}

// MARK: - Bytes

@Suite("Link import: file type from the bytes")
struct MediaSnifferTests {

    private func bytes(_ parts: [Any]) -> Data {
        var d = Data()
        for p in parts {
            if let s = p as? String { d.append(contentsOf: Array(s.utf8)) }
            if let b = p as? [UInt8] { d.append(contentsOf: b) }
            if let b = p as? [Int] { d.append(contentsOf: b.map { UInt8($0) }) }
        }
        d.append(Data(count: 64))
        return d
    }

    @Test("ISO media: the brand decides m4a, mov, m4v or mp4")
    func isoMedia() {
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x20], "ftypM4A "])) == .media(ext: "m4a"))
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x14], "ftypqt  "])) == .media(ext: "mov"))
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x1C], "ftypM4V "])) == .media(ext: "m4v"))
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x18], "ftypisom"])) == .media(ext: "mp4"))
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x18], "ftypmp42"])) == .media(ext: "mp4"))
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x18], "ftyp3gp4"])) == .media(ext: "mp4"))
        // A generic brand named .m4a still goes the video way, which reads
        // audio-only files too; .mov keeps its name.
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x18], "ftypisom"]), nameHint: "a.m4a") == .media(ext: "mp4"))
        #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x18], "ftypisom"]), nameHint: "a.mov") == .media(ext: "mov"))
    }

    @Test("HEIC, AVIF and other HEIF images are not media")
    func images() {
        for brand in ["heic", "heix", "mif1", "msf1", "avif"] {
            #expect(MediaSniffer.sniff(bytes([[0, 0, 0, 0x18], "ftyp" + brand]), nameHint: "photo.mp4") == .unknown, "\(brand)")
        }
    }

    @Test("Audio containers: wav, aiff, flac, caf, mp3, aac")
    func audio() {
        #expect(MediaSniffer.sniff(bytes(["RIFF", [0, 0, 0, 0], "WAVEfmt "])) == .media(ext: "wav"))
        #expect(MediaSniffer.sniff(bytes(["FORM", [0, 0, 0, 0], "AIFF"])) == .media(ext: "aiff"))
        #expect(MediaSniffer.sniff(bytes(["FORM", [0, 0, 0, 0], "AIFC"]), nameHint: "x.aif") == .media(ext: "aif"))
        #expect(MediaSniffer.sniff(bytes(["fLaC"])) == .media(ext: "flac"))
        #expect(MediaSniffer.sniff(bytes(["caff"])) == .media(ext: "caf"))
        #expect(MediaSniffer.sniff(bytes(["ID3", [4, 0, 0, 0, 0, 0, 0], [0xFF, 0xFB, 0x90, 0x00]])) == .media(ext: "mp3"))
        #expect(MediaSniffer.sniff(bytes(["ID3", [4, 0, 0, 0, 0, 0, 0], [0xFF, 0xF1, 0x50, 0x80]])) == .media(ext: "aac"))
        #expect(MediaSniffer.sniff(bytes([[0xFF, 0xFB, 0x90, 0x00]])) == .media(ext: "mp3"))
        #expect(MediaSniffer.sniff(bytes([[0xFF, 0xF1, 0x50, 0x80]])) == .media(ext: "aac"))
        #expect(MediaSniffer.sniff(bytes([[0xFF, 0xF9, 0x50, 0x80]])) == .media(ext: "aac"))
    }

    @Test("Containers macOS can't read are named, not guessed")
    func unreadable() {
        #expect(MediaSniffer.sniff(bytes([[0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x82, 0x84], "webm"])) == .unreadable(ext: "webm"))
        #expect(MediaSniffer.sniff(bytes([[0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x82, 0x88], "matroska"])) == .unreadable(ext: "mkv"))
        #expect(MediaSniffer.sniff(bytes(["OggS"])) == .unreadable(ext: "ogg"))
        #expect(MediaSniffer.sniff(bytes(["OggS"]), nameHint: "voice.opus") == .unreadable(ext: "opus"))
        #expect(MediaSniffer.sniff(bytes(["RIFF", [0, 0, 0, 0], "AVI LIST"])) == .unreadable(ext: "avi"))
        #expect(MediaSniffer.sniff(bytes([[0x30, 0x26, 0xB2, 0x75]])) == .unreadable(ext: "wmv"))
        #expect(MediaSniffer.sniff(bytes(["FLV", [1]])) == .unreadable(ext: "flv"))
    }

    @Test("Pages and other files are told apart from media, whatever the name says")
    func pagesAndOthers() {
        #expect(MediaSniffer.sniff(Data("<!DOCTYPE html><html><head>".utf8), nameHint: "call.mp4") == .html)
        #expect(MediaSniffer.sniff(Data("\u{FEFF}\n  <html lang=\"en\">".utf8)) == .html)
        #expect(MediaSniffer.sniff(Data("<?xml version=\"1.0\"?><Error>".utf8)) == .html)
        #expect(MediaSniffer.sniff(Data("{\"error\":\"x\"}".utf8), nameHint: "a.mp3") == .unknown)
        #expect(MediaSniffer.sniff(bytes(["PK", [3, 4]]), nameHint: "a.mp4") == .unknown)
        #expect(MediaSniffer.sniff(Data("%PDF-1.7".utf8)) == .unknown)
        #expect(MediaSniffer.sniff(Data()) == .unknown)
    }
}

// MARK: - Names

@Suite("Link import: naming the file")
struct LinkFileNameTests {

    @Test("Content-Disposition: filename* wins, quotes and semicolons survive")
    func contentDisposition() {
        #expect(LinkFileName.fromContentDisposition("attachment; filename=\"Call; Monday.mp4\"") == "Call; Monday.mp4")
        #expect(LinkFileName.fromContentDisposition("attachment; filename=plain.m4a") == "plain.m4a")
        #expect(LinkFileName.fromContentDisposition(
            "attachment; filename=\"Vstrecha.mp4\"; filename*=UTF-8''%D0%92%D1%81%D1%82%D1%80%D0%B5%D1%87%D0%B0.mp4"
        ) == "Встреча.mp4")
        #expect(LinkFileName.fromContentDisposition("attachment; filename=\"../../etc/passwd\"") == "etc passwd")
        #expect(LinkFileName.fromContentDisposition("inline") == nil)
        #expect(LinkFileName.fromContentDisposition(nil) == nil)
    }

    @Test("The URL's last component names the file only when it looks like one")
    func fromURL() {
        #expect(LinkFileName.fromURL(URL(string: "https://www.dropbox.com/s/abc/Call%20Monday.mp4?dl=1")) == "Call Monday.mp4")
        #expect(LinkFileName.fromURL(URL(string: "https://drive.google.com/uc?export=download&id=x")) == nil)
        #expect(LinkFileName.fromURL(URL(string: "https://example.com/")) == nil)
    }

    @Test("The extension follows the bytes; a date in the name is not an extension")
    func extensionFollowsBytes() {
        #expect(LinkFileName.withExtension("Call.mp4", sniffed: "mp4") == "Call.mp4")
        #expect(LinkFileName.withExtension("Call.mp4", sniffed: "wav") == "Call.wav")
        #expect(LinkFileName.withExtension("Call.MP3", sniffed: "mp3") == "Call.MP3")
        #expect(LinkFileName.withExtension("Call.aif", sniffed: "aiff") == "Call.aif")
        #expect(LinkFileName.withExtension("Call 12.11.2026", sniffed: "m4a") == "Call 12.11.2026.m4a")
        #expect(LinkFileName.withExtension("Recording", sniffed: "mp4") == "Recording.mp4")
        #expect(LinkFileName.withExtension("talk.webm", sniffed: "mp4") == "talk.mp4")
    }

    @Test("Names are cleaned and capped")
    func sanitize() {
        #expect(LinkFileName.sanitize("..hidden.mp3") == "hidden.mp3")
        #expect(LinkFileName.sanitize("a/b:c\u{0}d.mp3") == "a b c d.mp3")
        let long = String(repeating: "x", count: 400) + ".mp4"
        let capped = LinkFileName.sanitize(long)
        #expect(capped.count == 150)
        #expect(capped.hasSuffix(".mp4"))
    }
}

// MARK: - Download against a fake HTTP layer

/// Answers by URL; records what was asked. No network.
nonisolated private final class FakeHTTP: LinkHTTPClient, @unchecked Sendable {
    struct Reply {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data()
        /// Content-Length the "server" announces; the body's size if nil.
        var announced: Int64?
        /// No Content-Length at all.
        var unknownLength = false
        /// Hand the body over in pieces of this size, as a network does;
        /// the whole body at once if nil.
        var chunk: Int?
    }

    private let lock = NSLock()
    private var asked: [URL] = []
    private let route: @Sendable (URL) -> Reply?

    init(_ route: @escaping @Sendable (URL) -> Reply?) {
        self.route = route
    }

    var requests: [URL] { lock.withLock { asked } }

    func fetch(
        _ request: URLRequest,
        to destination: URL,
        onProgress: @escaping @Sendable (HTTPURLResponse, Int64, Int64?, Data) throws -> Void
    ) async throws -> HTTPURLResponse {
        let url = try #require(request.url)
        #expect(request.httpShouldHandleCookies == false)
        lock.withLock { asked.append(url) }
        guard let reply = route(url) else { throw URLError(.cannotFindHost) }
        let response = try #require(HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers))
        try reply.body.write(to: destination)
        let expected = reply.unknownLength ? nil : reply.announced ?? Int64(reply.body.count)
        let head = reply.body.prefix(MediaSniffer.headerLength)
        let step = reply.chunk ?? max(reply.body.count, 1)
        var received = 0
        repeat {
            received = min(reply.body.count, received + step)
            try onProgress(response, Int64(received), expected, head)
        } while received < reply.body.count
        return response
    }
}

/// A class so that `deinit` removes what one test wrote: Swift Testing
/// makes a new instance for every test.
@Suite("Link import: download")
final class LinkDownloaderTests {

    nonisolated static let mp3 = Data([0x49, 0x44, 0x33, 4, 0, 0, 0, 0, 0, 0, 0xFF, 0xFB, 0x90, 0x00] + [UInt8](repeating: 0, count: 2048))
    nonisolated static let mp4 = Data([0, 0, 0, 0x18] + Array("ftypisom".utf8) + [UInt8](repeating: 0, count: 2048))
    nonisolated static let webm = Data([0x1A, 0x45, 0xDF, 0xA3, 0x9F, 0x42, 0x82, 0x84] + Array("webm".utf8) + [UInt8](repeating: 0, count: 256))

    /// Everything this test downloads or creates lives under here.
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("daisy-link-test-\(UUID().uuidString)", isDirectory: true)

    deinit { try? FileManager.default.removeItem(at: root) }

    private func downloader(_ http: FakeHTTP, free: Int64? = 100 * 1024 * 1024 * 1024, max: Int64 = LinkDownloader.defaultMaxBytes) -> LinkDownloader {
        var d = LinkDownloader(http: http)
        d.tempRoot = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        d.maxBytes = max
        d.freeSpace = { _ in free }
        return d
    }

    private func leftovers(_ d: LinkDownloader) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: d.downloadsFolder.path)) ?? []
    }

    private func failure(_ d: LinkDownloader, _ link: String) async -> Error? {
        do {
            let source = try LinkResolver.classify(link)
            let result = try await d.download(source) { _ in }
            result.discard()
            return nil
        } catch {
            return error
        }
    }

    @Test("A direct link: named from Content-Disposition, extension from the bytes, dated from Last-Modified")
    func directLink() async throws {
        let http = FakeHTTP { _ in
            .init(headers: [
                "Content-Type": "audio/mpeg",
                "Content-Disposition": "attachment; filename=\"Weekly sync.bin\"",
                "Last-Modified": "Wed, 12 Nov 2025 09:30:00 GMT",
            ], body: Self.mp3)
        }
        let d = downloader(http)
        let reported = LockedBox<[LinkDownloadProgress]>([])
        let result = try await d.download(try LinkResolver.classify("https://files.example.com/x?id=1")) { p in
            reported.mutate { $0.append(p) }
        }
        #expect(result.fileURL.lastPathComponent == "Weekly sync.mp3")
        #expect(FileManager.default.fileExists(atPath: result.fileURL.path))
        #expect(result.fileURL.deletingLastPathComponent() == result.directory)
        let attrs = try FileManager.default.attributesOfItem(atPath: result.fileURL.path)
        #expect((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 == 1_762_939_800)
        #expect(reported.value.last?.received == Int64(Self.mp3.count))
        result.discard()
        #expect(!FileManager.default.fileExists(atPath: result.directory.path))
    }

    @Test("Google Drive's virus-scan page: its form leads to the file")
    func driveConfirmation() async throws {
        let id = "1AbCdEfGhIjKlMnOpQrSt"
        let page = """
        <!DOCTYPE html><html><head><title>Google Drive - Virus scan warning</title></head><body>
        <form id="download-form" action="https://drive.usercontent.google.com/download" method="get">
        <input type="submit" id="uc-download-link" value="Download anyway">
        <input type="hidden" name="id" value="\(id)"><input type="hidden" name="export" value="download">
        <input type="hidden" name="confirm" value="t"><input type="hidden" name="uuid" value="abc-123">
        </form></body></html>
        """
        let http = FakeHTTP { url in
            if url.host == "drive.google.com" {
                return .init(headers: ["Content-Type": "text/html; charset=utf-8"], body: Data(page.utf8))
            }
            if url.host == "drive.usercontent.google.com" {
                return .init(headers: [
                    "Content-Type": "video/mp4",
                    "Content-Disposition": "attachment; filename=\"Board meeting.mp4\"",
                ], body: Self.mp4)
            }
            return nil
        }
        let d = downloader(http)
        let result = try await d.download(try LinkResolver.classify("https://drive.google.com/file/d/\(id)/view")) { _ in }
        #expect(result.fileURL.lastPathComponent == "Board meeting.mp4")
        let second = try #require(http.requests.last)
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: second, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(items == ["id": id, "export": "download", "confirm": "t", "uuid": "abc-123"])
        #expect(http.requests.count == 2)
        result.discard()
    }

    @Test("Google Drive's older confirm link works too")
    func driveOldConfirmation() {
        let html = #"<a id="uc-download-link" href="/uc?export=download&amp;confirm=Xy_9&amp;id=abc">Download anyway</a>"#
        let url = LinkDownloader.driveConfirmURL(html: html, fileID: "abcdefghijk")
        #expect(url?.absoluteString == "https://drive.usercontent.google.com/download?id=abcdefghijk&export=download&confirm=Xy_9")
        #expect(LinkDownloader.driveConfirmURL(html: "<html><title>Sign in</title></html>", fileID: "abcdefghijk") == nil)
        let keyed = LinkDownloader.driveConfirmURL(html: html, fileID: "abcdefghijk", resourceKey: "0-k")
        #expect(keyed.map { LinkResolver.queryItems($0)["resourcekey"] } == "0-k")
        let form = #"<form id="download-form" action="https://drive.usercontent.google.com/download"><input type="hidden" name="id" value="abcdefghijk"><input type="hidden" name="confirm" value="t"></form>"#
        let fromForm = LinkDownloader.driveConfirmURL(html: form, fileID: "abcdefghijk", resourceKey: "0-k")
        #expect(fromForm.map { LinkResolver.queryItems($0)["resourcekey"] } == "0-k")
    }

    @Test("A private Drive file (sign-in page) says to open access")
    func drivePrivate() async {
        let http = FakeHTTP { _ in
            .init(headers: ["Content-Type": "text/html"], body: Data("<html><title>Sign in - Google Accounts</title></html>".utf8))
        }
        let d = downloader(http)
        #expect(await failure(d, "https://drive.google.com/file/d/1AbCdEfGhIjKlMn/view") as? LinkImportError == .privateLink("Google Drive"))
        #expect(leftovers(d).isEmpty)
    }

    @Test("Drive's quota page says try later")
    func driveBusy() async {
        let http = FakeHTTP { _ in
            .init(headers: ["Content-Type": "text/html"], body: Data("<html>Google Drive - Quota exceeded. Too many users have viewed</html>".utf8))
        }
        #expect(await failure(downloader(http), "https://drive.google.com/open?id=1AbCdEfGhIjKlMn") as? LinkImportError == .busy("Google Drive"))
    }

    @Test("Status codes: 404 is not public, 429 is busy, 500 is an error")
    func statuses() async {
        for (status, expected) in [(404, LinkImportError.privateLink("Dropbox")), (403, .privateLink("Dropbox")),
                                   (429, .busy("Dropbox")), (500, .httpStatus(500, "Dropbox"))] {
            let http = FakeHTTP { _ in .init(status: status, headers: ["Content-Type": "text/html"], body: Data("<html></html>".utf8)) }
            #expect(await failure(downloader(http), "https://www.dropbox.com/s/abc/Call.mp4?dl=0") as? LinkImportError == expected)
        }
    }

    @Test("A direct link to a web page is a page, not a file")
    func webPage() async {
        let http = FakeHTTP { _ in .init(headers: ["Content-Type": "text/html"], body: Data("<!doctype html><html></html>".utf8)) }
        #expect(await failure(downloader(http), "https://example.com/watch/123") as? LinkImportError == .webPage)
        // The server lies about the type; the bytes don't.
        let lying = FakeHTTP { _ in .init(headers: ["Content-Type": "video/mp4"], body: Data("<html><body>Not found</body></html>".utf8)) }
        #expect(await failure(downloader(lying), "https://example.com/a.mp4") as? LinkImportError == .webPage)
    }

    @Test("A video the server calls text/html is still a video, past the 2 MB page limit")
    func bytesBeatContentType() async throws {
        let big = Self.mp4 + Data(count: 3 * 1024 * 1024)
        let http = FakeHTTP { _ in .init(headers: ["Content-Type": "text/html; charset=utf-8"], body: big) }
        let result = try await downloader(http).download(try LinkResolver.classify("https://example.com/talk.mp4")) { _ in }
        #expect(result.fileURL.lastPathComponent == "talk.mp4")
        result.discard()
        // A real page past 2 MB is cut off.
        let page = Data("<!doctype html><html>".utf8) + Data(repeating: 0x20, count: 3 * 1024 * 1024)
        let pageHTTP = FakeHTTP { _ in .init(headers: ["Content-Type": "video/mp4"], body: page) }
        #expect(await failure(downloader(pageHTTP), "https://example.com/talk.mp4") as? LinkImportError == .webPage)
    }

    @Test("The size limit reads as 5 GB")
    func limitText() {
        #expect(LinkDownloader.defaultMaxBytes == 5_000_000_000)
        #expect(LinkDownloader.bytes(LinkDownloader.defaultMaxBytes).replacingOccurrences(of: "\u{00A0}", with: " ") == "5 GB")
    }

    @Test("At launch a running Daisy's downloads stay and a gone one's are removed with its lock")
    func abandonedDownloads() throws {
        let fm = FileManager.default
        let area = root.appendingPathComponent("Daisy-LinkImport", isDirectory: true)
        let live = try #require(LinkDownloadOwner.claim(in: area, name: "live"))
        let liveFile = live.folder.appendingPathComponent("in-progress/download.part")
        try fm.createDirectory(at: liveFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: liveFile)
        var gone = LinkDownloadOwner.claim(in: area, name: "gone")
        let goneFolder = try #require(gone?.folder)
        let goneLock = try #require(gone?.lockFile)
        try Data("x".utf8).write(to: goneFolder.appendingPathComponent("call.mp3"))
        // Its process ends: the system lets go of the lock.
        gone = nil

        withExtendedLifetime(live) {
            LinkDownloadFolders.removeAbandoned(in: area)
            #expect(fm.fileExists(atPath: liveFile.path))
            #expect(fm.fileExists(atPath: live.lockFile.path))
        }
        #expect(!fm.fileExists(atPath: goneFolder.path))
        #expect(!fm.fileExists(atPath: goneLock.path))
    }

    @Test("A folder without a lock goes only once it has been untouched for a day")
    func locklessFolders() throws {
        let fm = FileManager.default
        let area = root.appendingPathComponent("Daisy-LinkImport", isDirectory: true)
        let old = area.appendingPathComponent("old", isDirectory: true)
        let recent = area.appendingPathComponent("recent", isDirectory: true)
        for folder in [old, recent] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appendingPathComponent("call.mp3"))
        }
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-2 * 24 * 3600)], ofItemAtPath: old.path)
        LinkDownloadFolders.removeAbandoned(in: area)
        #expect(!fm.fileExists(atPath: old.path))
        #expect(fm.fileExists(atPath: recent.path))
    }

    @Test("The disk keeps the reserve all the way: the rest of the file plus 1 GB must fit")
    func reserveRule() {
        let reserve = LinkDownloader.defaultReserveBytes
        #expect(LinkDownloader.spaceError(free: reserve, received: 10, expected: nil, reserve: reserve) == nil)
        // No Content-Length: what the file needs isn't known, so no figure.
        #expect(LinkDownloader.spaceError(free: reserve - 1, received: 10, expected: nil, reserve: reserve) == .notEnoughSpace(nil))
        #expect(LinkDownloader.spaceError(free: reserve + 500, received: 100, expected: 600, reserve: reserve) == nil)
        #expect(LinkDownloader.spaceError(free: reserve + 499, received: 100, expected: 600, reserve: reserve) == .notEnoughSpace(600 + reserve))
    }

    @Test("Out of space: the size it needs when it's known, no figure when it isn't")
    func spaceMessages() throws {
        let known = try #require(LinkImportError.notEnoughSpace(4_000_000_000).errorDescription)
        #expect(known.contains(LinkDownloader.bytes(4_000_000_000)))
        let unknown = try #require(LinkImportError.notEnoughSpace(nil).errorDescription)
        #expect(!unknown.isEmpty)
        #expect(unknown.rangeOfCharacter(from: .decimalDigits) == nil)
        #expect(!unknown.hasSuffix("."))
        // The disk filling up mid-download has no figure either.
        #expect(LinkDownloader.normalize(CocoaError(.fileWriteOutOfSpace)) as? LinkImportError == .notEnoughSpace(nil))
    }

    @Test("Without a Content-Length, less than the reserve free stops the download")
    func reserveWithoutLength() async throws {
        let http = FakeHTTP { _ in .init(headers: ["Content-Type": "audio/mpeg"], body: Self.mp3, unknownLength: true) }
        let short = downloader(http, free: LinkDownloader.defaultReserveBytes - 1)
        #expect(await failure(short, "https://example.com/a.mp3") as? LinkImportError == .notEnoughSpace(nil))
        #expect(leftovers(short).isEmpty)

        let enough = downloader(http, free: LinkDownloader.defaultReserveBytes + 1024 * 1024)
        let result = try await enough.download(try LinkResolver.classify("https://example.com/a.mp3")) { _ in }
        #expect(result.fileURL.lastPathComponent == "a.mp3")
        result.discard()
    }

    @Test("Progress comes every 256 KB as the pieces arrive, and once more at the end")
    func progressEvery256KB() async throws {
        let piece = 64 * 1024
        let body = Self.mp3 + Data(count: 20 * piece - Self.mp3.count + 100)
        let http = FakeHTTP { _ in .init(headers: ["Content-Type": "audio/mpeg"], body: body, chunk: piece) }
        let reports = LockedBox<[LinkDownloadProgress]>([])
        let result = try await downloader(http).download(try LinkResolver.classify("https://example.com/a.mp3")) { p in
            reports.mutate { $0.append(p) }
        }
        let seen = reports.value.map(\.received)
        // Each 256 KB (four pieces), then the last 100 bytes that finish the file.
        #expect(seen == [4, 8, 12, 16, 20].map { Int64($0 * piece) } + [Int64(body.count)])
        #expect(reports.value.allSatisfy { $0.expected == Int64(body.count) })
        result.discard()
    }

    @Test("A download is renamed into the session on the same volume, not copied")
    func downloadRenamedIntoPlace() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("daisy-link-place-\(UUID().uuidString)")
        let staging = base.appendingPathComponent(".staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("Call.mp3")
        try Self.mp3.write(to: source)
        let inode = try FileManager.default.attributesOfItem(atPath: source.path)[.systemFileNumber] as? Int
        let destination = staging.appendingPathComponent("system_audio.mp3")
        try AudioImporter.placeDownload(source, at: destination, staging: staging)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try Data(contentsOf: destination) == Self.mp3)
        // Same file, new name: no second copy on disk.
        #expect(try FileManager.default.attributesOfItem(atPath: destination.path)[.systemFileNumber] as? Int == inode)
    }

    @Test("webm, zip and other files are refused after a look at the bytes")
    func wrongTypes() async {
        let webm = FakeHTTP { _ in .init(headers: ["Content-Type": "video/webm"], body: Self.webm) }
        #expect(await failure(downloader(webm), "https://example.com/talk.webm") as? LinkImportError == .containerUnsupported("talk.webm"))
        let zip = FakeHTTP { _ in .init(headers: ["Content-Type": "application/zip"], body: Data([0x50, 0x4B, 3, 4] + [UInt8](repeating: 0, count: 64))) }
        #expect(await failure(downloader(zip), "https://example.com/calls.zip") as? LinkImportError == .notMedia)
    }

    @Test("Too large or no room: stopped from the announced size, folder removed")
    func limits() async {
        let big = FakeHTTP { _ in .init(headers: ["Content-Type": "video/mp4"], body: Self.mp4, announced: 6 * 1024 * 1024 * 1024) }
        let d1 = downloader(big)
        #expect(await failure(d1, "https://example.com/a.mp4") as? LinkImportError == .tooLarge(LinkDownloader.defaultMaxBytes))
        #expect(leftovers(d1).isEmpty)

        let fits = FakeHTTP { _ in .init(headers: ["Content-Type": "video/mp4"], body: Self.mp4, announced: 3 * 1024 * 1024 * 1024) }
        let d2 = downloader(fits, free: 2 * 1024 * 1024 * 1024)
        let error = await failure(d2, "https://example.com/a.mp4") as? LinkImportError
        #expect(error == .notEnoughSpace(3 * 1024 * 1024 * 1024 + LinkDownloader.defaultReserveBytes))
        #expect(leftovers(d2).isEmpty)

        // No Content-Length: the bytes themselves are counted.
        let unknown = FakeHTTP { _ in .init(headers: ["Content-Type": "audio/mpeg"], body: Self.mp3, unknownLength: true) }
        #expect(await failure(downloader(unknown, max: 100), "https://example.com/a.mp3") as? LinkImportError == .tooLarge(100))
    }

    @Test("Yandex Disk: metadata names the file, the API gives the address")
    func yandex() async throws {
        let http = FakeHTTP { url in
            switch (url.host, url.path) {
            case ("cloud-api.yandex.net", "/v1/disk/public/resources"):
                return .init(headers: ["Content-Type": "application/json"], body: Data(#"{"type":"file","name":"Планёрка.m4a","size":2062,"modified":"2025-11-12T09:30:00+00:00"}"#.utf8))
            case ("cloud-api.yandex.net", "/v1/disk/public/resources/download"):
                return .init(headers: ["Content-Type": "application/json"], body: Data(#"{"href":"https://downloader.disk.yandex.ru/disk/abc?filename=x","method":"GET","templated":false}"#.utf8))
            case ("downloader.disk.yandex.ru", _):
                return .init(headers: ["Content-Type": "application/octet-stream"], body: Self.mp3)
            default:
                return nil
            }
        }
        let d = downloader(http)
        let result = try await d.download(try LinkResolver.classify("https://disk.yandex.ru/d/AbCd123XyZ")) { _ in }
        // The bytes are MP3 whatever the name said.
        #expect(result.fileURL.lastPathComponent == "Планёрка.mp3")
        let first = try #require(http.requests.first)
        #expect(LinkResolver.queryItems(first)["public_key"] == "https://disk.yandex.ru/d/AbCd123XyZ")
        #expect(http.requests.count == 3)
        result.discard()
    }

    @Test("Yandex Disk: a shared folder and a missing file are refused")
    func yandexRefusals() async {
        let folder = FakeHTTP { url in
            url.host == "cloud-api.yandex.net"
                ? .init(headers: ["Content-Type": "application/json"], body: Data(#"{"type":"dir","name":"Calls"}"#.utf8))
                : nil
        }
        let service = String(localized: "Yandex Disk")
        #expect(await failure(downloader(folder), "https://yadi.sk/d/AbCd123XyZ") as? LinkImportError == .folder(service))
        let missing = FakeHTTP { _ in
            .init(status: 404, headers: ["Content-Type": "application/json"], body: Data(#"{"error":"DiskNotFoundError"}"#.utf8))
        }
        #expect(await failure(downloader(missing), "https://disk.yandex.ru/d/AbCd123XyZ") as? LinkImportError == .privateLink(service))
    }

    @Test("Dropbox: the name comes from the link when the server gives none")
    func dropboxName() async throws {
        let http = FakeHTTP { _ in .init(headers: ["Content-Type": "application/binary"], body: Self.mp4) }
        let result = try await downloader(http).download(try LinkResolver.classify("https://www.dropbox.com/scl/fi/xyz/Demo%20day.mp4?rlkey=k&dl=0")) { _ in }
        #expect(result.fileURL.lastPathComponent == "Demo day.mp4")
        #expect(http.requests.first.flatMap { LinkResolver.queryItems($0)["dl"] } == "1")
        result.discard()
    }

    @Test("Network errors read as words; a cancelled transfer stays cancelled")
    func errors() {
        #expect(LinkDownloader.normalize(URLError(.cancelled)) is CancellationError)
        #expect(LinkDownloader.normalize(URLError(.notConnectedToInternet)) as? LinkImportError
                == .network(URLError(.notConnectedToInternet).localizedDescription))
        #expect(LinkDownloader.normalize(LinkImportError.webPage) as? LinkImportError == .webPage)
    }
}

/// A value the fake's Sendable callbacks can write to.
nonisolated private final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { lock.withLock { stored } }
    func mutate(_ body: (inout T) -> Void) { lock.withLock { body(&stored) } }
}

// MARK: - The real URLSession client against a URLProtocol stub

/// Plays a scripted server inside the session (`protocolClasses`): no
/// network. One script at a time, so its suite runs serialized.
nonisolated final class LinkStubProtocol: URLProtocol, @unchecked Sendable {
    typealias Script = @Sendable (URLRequest, LinkStubProtocol) -> Void

    private static let shared = OSAllocatedUnfairLock<(script: Script?, requests: [URL])>(uncheckedState: (nil, []))

    static func install(_ script: @escaping Script) {
        shared.withLockUnchecked { $0 = (script, []) }
    }

    static var requests: [URL] { shared.withLockUnchecked { $0.requests } }

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LinkStubProtocol.self]
        return config
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let script = Self.shared.withLockUnchecked { state -> Script? in
            if let url = request.url { state.requests.append(url) }
            return state.script
        }
        guard let script else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        script(request, self)
    }

    override func stopLoading() {}

    func respond(status: Int = 200, _ headers: [String: String]) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    func send(_ data: Data) { client?.urlProtocol(self, didLoad: data) }
    func finish() { client?.urlProtocolDidFinishLoading(self) }

    func redirect(to url: URL) {
        let response = HTTPURLResponse(url: request.url!, statusCode: 302, httpVersion: "HTTP/1.1",
                                       headerFields: ["Location": url.absoluteString])!
        client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: url), redirectResponse: response)
    }
}

@Suite("Link import: the URLSession client", .serialized)
final class LinkSessionClientTests {

    /// Everything this test downloads lives under here; removed after it.
    private let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("daisy-link-session-\(UUID().uuidString)", isDirectory: true)

    deinit { try? FileManager.default.removeItem(at: root) }

    private func downloader(free: Int64? = 100 * 1024 * 1024 * 1024) -> LinkDownloader {
        var d = LinkDownloader(http: URLSessionLinkHTTPClient(configuration: { LinkStubProtocol.configuration() }))
        d.tempRoot = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        d.freeSpace = { _ in free }
        return d
    }

    private func leftovers(_ d: LinkDownloader) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: d.downloadsFolder.path)) ?? []
    }

    nonisolated static func mp3(_ count: Int) -> Data {
        LinkDownloaderTests.mp3 + Data(count: max(0, count - LinkDownloaderTests.mp3.count))
    }

    @Test("A redirect to http is refused")
    func redirectToHTTP() async {
        LinkStubProtocol.install { _, stub in stub.redirect(to: URL(string: "http://example.com/a.mp3")!) }
        let d = downloader()
        do {
            let r = try await d.download(try LinkResolver.classify("https://example.com/a.mp3")) { _ in }
            r.discard()
            Issue.record("downloaded over a redirect to http")
        } catch {
            #expect(error as? LinkImportError == .notSecure)
        }
        #expect(leftovers(d).isEmpty)
    }

    /// URLSession may hand a stub's pieces over in one go when the machine is
    /// busy, so how often progress comes is tested against the fake layer
    /// (`progressEvery256KB`); here only what holds however the bytes arrive.
    @Test("Progress through URLSession only grows, ends at the file's size, and the file is whole")
    func chunkedProgress() async throws {
        let body = Self.mp3(20 * 64 * 1024)
        LinkStubProtocol.install { _, stub in
            stub.respond(["Content-Type": "audio/mpeg", "Content-Length": "\(body.count)"])
            var offset = 0
            while offset < body.count {
                stub.send(body.subdata(in: offset..<min(body.count, offset + 64 * 1024)))
                offset += 64 * 1024
            }
            stub.finish()
        }
        let reports = LockedBox<[LinkDownloadProgress]>([])
        let result = try await downloader().download(try LinkResolver.classify("https://example.com/calls/a.mp3")) { p in
            reports.mutate { $0.append(p) }
        }
        #expect(try Data(contentsOf: result.fileURL) == body)
        let seen = reports.value.map(\.received)
        #expect(seen == seen.sorted())
        #expect(seen.last == Int64(body.count))
        #expect(reports.value.allSatisfy { $0.expected == Int64(body.count) })
        result.discard()
    }

    @Test("Without a Content-Length the disk is checked as the bytes come in")
    func diskCheckWithoutLength() async {
        LinkStubProtocol.install { _, stub in
            stub.respond(["Content-Type": "audio/mpeg"])
            for i in 0..<10 { stub.send(i == 0 ? LinkSessionClientTests.mp3(64 * 1024) : Data(count: 64 * 1024)) }
            stub.finish()
        }
        var d = downloader(free: 100)
        d.spaceCheckInterval = 64 * 1024
        do {
            let r = try await d.download(try LinkResolver.classify("https://example.com/a.mp3")) { _ in }
            r.discard()
            Issue.record("a full disk was not noticed")
        } catch {
            // No Content-Length: no figure for what the file needs.
            #expect(error as? LinkImportError == .notEnoughSpace(nil))
        }
        #expect(leftovers(d).isEmpty)
    }

    @Test("Cancelling stops the transfer and deletes its folder")
    func cancelDeletesFolder() async {
        LinkStubProtocol.install { _, stub in
            stub.respond(["Content-Type": "video/mp4"])
            stub.send(LinkDownloaderTests.mp4 + Data(count: 300 * 1024))
            // …and never finishes.
        }
        let d = downloader()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            try await d.download(try LinkResolver.classify("https://example.com/a.mp4")) { _ in signal.yield() }
        }
        for await _ in started { break }
        #expect(!leftovers(d).isEmpty)
        task.cancel()
        let result = await task.result
        switch result {
        case .success(let r):
            r.discard()
            Issue.record("a cancelled download finished")
        case .failure(let error):
            #expect(error is CancellationError)
        }
        #expect(leftovers(d).isEmpty)
    }

    @Test("Drive's resourcekey reaches both the first request and the confirmed one")
    func driveResourceKey() async throws {
        let id = "1AbCdEfGhIjKlMnOpQrSt"
        let page = #"<html><form id="download-form" action="https://drive.usercontent.google.com/download"><input type="hidden" name="id" value="\#(id)"><input type="hidden" name="export" value="download"><input type="hidden" name="confirm" value="t"></form></html>"#
        LinkStubProtocol.install { request, stub in
            if request.url?.host == "drive.google.com" {
                stub.respond(["Content-Type": "text/html"])
                stub.send(Data(page.utf8))
            } else {
                stub.respond(["Content-Type": "video/mp4", "Content-Disposition": "attachment; filename=\"Kickoff.mp4\""])
                stub.send(LinkDownloaderTests.mp4)
            }
            stub.finish()
        }
        let result = try await downloader().download(
            try LinkResolver.classify("https://drive.google.com/file/d/\(id)/view?resourcekey=0-Key_1")
        ) { _ in }
        #expect(result.fileURL.lastPathComponent == "Kickoff.mp4")
        let requests = LinkStubProtocol.requests
        #expect(requests.count == 2)
        #expect(requests.map { LinkResolver.queryItems($0)["resourcekey"] } == ["0-Key_1", "0-Key_1"])
        #expect(requests.last?.host == "drive.usercontent.google.com")
        result.discard()
    }
}

// MARK: - Files opened from Finder while the Library is busy

@Suite("Link import: files from Finder wait their turn")
struct PendingFilesStepTests {

    @Test("Either dialog up: the files wait for it, whatever the runner does")
    func waitForDialog() {
        for runnerBusy in [false, true] {
            #expect(PendingFilesStep.next(linkDialogOpen: true, importDialogOpen: false, runnerBusy: runnerBusy) == .waitForDialog)
            #expect(PendingFilesStep.next(linkDialogOpen: false, importDialogOpen: true, runnerBusy: runnerBusy) == .waitForDialog)
        }
    }

    @Test("No dialog but an import running: the files wait for it, then open")
    func waitForRunner() {
        #expect(PendingFilesStep.next(linkDialogOpen: false, importDialogOpen: false, runnerBusy: true) == .waitForRunner)
        #expect(PendingFilesStep.next(linkDialogOpen: false, importDialogOpen: false, runnerBusy: false) == .open)
    }

    @Test("A second open while files wait joins them, without duplicates; every open is noticed")
    func openingAgainAddsToTheWaitingFiles() {
        let a = URL(fileURLWithPath: "/Users/me/Calls/A.m4a")
        let b = URL(fileURLWithPath: "/Users/me/Calls/B.mp3")
        var waiting = WaitingImportFiles()
        waiting.add([a])
        waiting.announced = true
        waiting.add([b])
        #expect(waiting.urls == [a, b])
        // The newcomer is told it waits too.
        #expect(!waiting.announced)
        waiting.announced = true
        // The same file again, spelled differently: still one, and the
        // person isn't told twice — but the open is counted.
        waiting.add([URL(fileURLWithPath: "/Users/me/Calls/./A.m4a")])
        #expect(waiting.urls == [a, b])
        #expect(waiting.announced)
        #expect(waiting.arrivals == 3)
        #expect(waiting.take() == [a, b])
        #expect(waiting.isEmpty)
        #expect(!waiting.announced)
        // The count of opens goes on, so the next one is noticed whatever its size.
        waiting.add([a])
        #expect(waiting.arrivals == 4)
    }
}
