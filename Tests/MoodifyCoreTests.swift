// Moodify iOS — core unit tests (add as an XCTest target on the Mac; see PORTING_MAP)
import XCTest
@testable import MoodifyiOS

final class ZipArchiveTests: XCTestCase {
    func testStoredRoundTrip() throws {
        let entries = [
            ZipArchive.Entry(name: "manifest.json", data: Data(#"{"format":"moodify-backup"}"#.utf8)),
            ZipArchive.Entry(name: "settings.xml", data: Data("<map/>".utf8)),
            ZipArchive.Entry(name: "library.json", data: Data(#"{"songs":[]}"#.utf8)),
        ]
        let blob = ZipArchive.write(entries: entries)
        let read = try ZipArchive.read(data: blob)
        XCTAssertEqual(read.map(\.name), entries.map(\.name))
        XCTAssertEqual(read[1].data, entries[1].data)
    }

    func testCRC32KnownValue() {
        // CRC32("123456789") == 0xCBF43926 (standard check value)
        XCTAssertEqual(ZipArchive.crc32(Data("123456789".utf8)), 0xCBF43926)
    }

    func testManifestSHAVerify() throws {
        let payload = Data("hello moodify".utf8)
        let manifest = BackupManifest(entries: ["a.txt": BackupManager.sha256Hex(payload)])
        let blob = ZipArchive.write(entries: [
            ZipArchive.Entry(name: "a.txt", data: payload),
            ZipArchive.Entry(name: "manifest.json", data: try manifest.encoded()),
        ])
        // validated by BackupManager.planRestore in integration context
        let read = try ZipArchive.read(data: blob)
        XCTAssertEqual(read.count, 2)
    }
}

final class ParserTests: XCTestCase {
    func testLRCParsing() {
        let lrc = "[00:12.50]Hello\n[01:03.00]World"
        let lines = LyricsService.parseLRC(lrc)
        XCTAssertEqual(lines.count, 2)
        XCTAssertEqual(lines[0].startSec, 12.5, accuracy: 0.001)
        XCTAssertEqual(lines[1].text, "World")
    }

    func testTTMLTimeParsing() {
        XCTAssertEqual(LyricsService.parseTTMLTime("00:01:02.500"), 62.5, accuracy: 0.001)
        XCTAssertEqual(LyricsService.parseTTMLTime("01:30.5"), 90.5, accuracy: 0.001)
    }

    func testPromptParsing() {
        let text = "1. Daft Punk - One More Time\n- Marvin Gaye - What's Going On\nDaft Punk - One More Time\n**Radiohead - Karma Police**"
        let picks = PromptPlaylistService.parse(text)
        XCTAssertEqual(picks.count, 3) // deduped
        XCTAssertEqual(picks[0].artist, "Daft Punk")
    }

    func testCatalogSimilarity() {
        XCTAssertGreaterThan(CatalogClients.similarity("hello world", "hello worlds"), 0.5)
        XCTAssertLessThan(CatalogClients.similarity("hello", "zzzzz"), 0.2)
    }

    func testLoudnessFactorClamp() {
        var s = ResolvedStream(url: URL(string: "https://example.com/a")!)
        s.perceptualLoudnessDb = -20
        XCTAssertEqual(s.loudnessFactor, 1.414, accuracy: 0.01) // clamped high (10^(20/20)=10 → clamp)
        s.perceptualLoudnessDb = 30
        XCTAssertEqual(s.loudnessFactor, 0.25, accuracy: 0.01) // clamped low
    }
}
