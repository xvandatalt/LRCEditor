import XCTest
@testable import LrcCore

final class LrcCoreTests: XCTestCase {
    func testFormatAndParseTimeStandard() {
        XCTAssertEqual(LrcTimeCodec.formatTime(ms: 0, isHourLong: false), "0:00.00")
        XCTAssertEqual(LrcTimeCodec.formatTime(ms: 0, isHourLong: false, twoDigitMinutes: true), "00:00.00")
        XCTAssertEqual(LrcTimeCodec.formatTime(ms: 65_250, isHourLong: false), "1:05.25")
        XCTAssertEqual(LrcTimeCodec.formatTime(ms: 3_665_000, isHourLong: true), "1:01:05")

        XCTAssertEqual(LrcTimeCodec.parseTime("01:05.25"), 65_250)
        XCTAssertEqual(LrcTimeCodec.parseTime("1:05.5"), 65_500)
        XCTAssertEqual(LrcTimeCodec.parseTime("01:02:03"), 3_723_000)
        XCTAssertEqual(LrcTimeCodec.parseTime("01:02:03.45"), 3_723_450)
        XCTAssertNil(LrcTimeCodec.parseTime("abc"))
        XCTAssertNil(LrcTimeCodec.parseTime("12:34.56.78"))
        XCTAssertNil(LrcTimeCodec.parseTime(""))
    }

    func testQuantizedNudgeTime() {
        // Non-hour song uses 250ms steps
        XCTAssertEqual(LrcTimeCodec.nudgeTime(currentMs: 1_120, direction: 1, isHourLong: false, maxDurationMs: 60_000), 1_250)
        XCTAssertEqual(LrcTimeCodec.nudgeTime(currentMs: 1_120, direction: -1, isHourLong: false, maxDurationMs: 60_000), 750)
        XCTAssertEqual(LrcTimeCodec.nudgeTime(currentMs: 100, direction: -1, isHourLong: false, maxDurationMs: 60_000), 0)
        // Clamped below maxDurationMs
        XCTAssertEqual(LrcTimeCodec.nudgeTime(currentMs: 59_800, direction: 1, isHourLong: false, maxDurationMs: 60_000), 59_750)
        // Hour-long song uses 1000ms steps
        XCTAssertEqual(LrcTimeCodec.nudgeTime(currentMs: 3_600_450, direction: 1, isHourLong: true, maxDurationMs: 7_200_000), 3_601_000)
    }

    func testParseMultiTimestampAndSortBackfill() {
        let raw = """
        [ti:Test Song]
        [ar:Test Artist]
        [al:Test Album]

        [00:10.00]Verse 1
        [Chorus]
        [00:20.00][01:00.00]Sing along
        [00:30.00]Verse 2
        """

        let doc = LrcParser.parse(raw, mergeSameTimestamp: false)
        XCTAssertEqual(doc.metadata.title, "Test Song")
        XCTAssertEqual(doc.metadata.artist, "Test Artist")
        XCTAssertEqual(doc.metadata.album, "Test Album")
        XCTAssertTrue(doc.hasSyncedContent)

        // Expected order: Verse 1 (10s), [Chorus] (anchored at 20s), Sing along (20s), Verse 2 (30s), Sing along (60s)
        XCTAssertEqual(doc.lines.map(\.text), ["Verse 1", "[Chorus]", "Sing along", "Verse 2", "Sing along"])
        XCTAssertEqual(doc.lines.map(\.timeMs), [10_000, -1, 20_000, 30_000, 60_000])
    }

    func testParseOffsetDoesNotCorruptUntimedLines() {
        let raw = """
        [offset:500]
        [00:01.00]Line A
        Untimed Note
        [00:02.00]Line B
        """
        let doc = LrcParser.parse(raw, mergeSameTimestamp: false)
        XCTAssertEqual(doc.metadata.offsetMs, 500)
        XCTAssertEqual(doc.lines.count, 3)
        XCTAssertEqual(doc.lines[0].timeMs, 1_500)
        XCTAssertEqual(doc.lines[1].timeMs, -1) // Must remain untimed!
        XCTAssertEqual(doc.lines[2].timeMs, 2_500)
    }

    func testMergeSameTimestampForBilingualPreview() {
        let raw = """
        [00:05.00]Hello world
        [00:05.00]Xin chào thế giới
        [00:10.00]Next line
        """
        let editorDoc = LrcParser.parse(raw, mergeSameTimestamp: false)
        XCTAssertEqual(editorDoc.lines.count, 3)

        let previewDoc = LrcParser.parse(raw, mergeSameTimestamp: true)
        XCTAssertEqual(previewDoc.lines.count, 2)
        XCTAssertEqual(previewDoc.lines[0].text, "Hello world\nXin chào thế giới")
        XCTAssertEqual(previewDoc.lines[1].text, "Next line")
    }

    func testParseHHMMSSAndInstrumentalBlank() {
        let raw = """
        [01:02:03.50]Long track line
        [01:03:00.00]
        """
        let doc = LrcParser.parse(raw)
        XCTAssertEqual(doc.lines.count, 2)
        XCTAssertEqual(doc.lines[0].timeMs, 3_723_500)
        XCTAssertEqual(doc.lines[1].timeMs, 3_780_000)
        XCTAssertEqual(doc.lines[1].text, " ")
    }

    func testSerializeRoundTripWithMetadata() {
        let doc = LrcDocument(
            metadata: LrcMetadata(title: "Demo", artist: "Artist"),
            lines: [
                LrcLine(text: "First", timeMs: 1_250),
                LrcLine(text: "Second", timeMs: 65_500),
                LrcLine(text: "Untimed", timeMs: -1)
            ]
        )
        let lrc = LrcSerializer.serialize(document: doc, includeMetadata: true, twoDigitMinutes: true)
        XCTAssertEqual(
            lrc,
            "[ti:Demo]\n[ar:Artist]\n[00:01.25]First\n[01:05.50]Second\nUntimed"
        )
        let reparsed = LrcParser.parse(lrc)
        XCTAssertEqual(reparsed.metadata.title, "Demo")
        XCTAssertEqual(reparsed.lines.map(\.timeMs), [1_250, 65_500, -1])
    }

    func testBOMFileDecoder() {
        let utf8Bom = Data([0xEF, 0xBB, 0xBF]) + Data("[00:01.00]Tiếng Việt\r\n".utf8)
        let d1 = LrcFileDecoder.decode(utf8Bom)
        XCTAssertEqual(d1.encoding, .utf8BOM)
        XCTAssertEqual(d1.text, "[00:01.00]Tiếng Việt\n")

        let utf16le = Data([0xFF, 0xFE]) + "[00:02.00]Hi".data(using: .utf16LittleEndian)!
        let d2 = LrcFileDecoder.decode(utf16le)
        XCTAssertEqual(d2.encoding, .utf16LE)
        XCTAssertEqual(d2.text, "[00:02.00]Hi")

        let utf16be = Data([0xFE, 0xFF]) + "[00:03.00]Yo".data(using: .utf16BigEndian)!
        let d3 = LrcFileDecoder.decode(utf16be)
        XCTAssertEqual(d3.encoding, .utf16BE)
        XCTAssertEqual(d3.text, "[00:03.00]Yo")
    }

    func testLyricsIndexBinarySearchAndABRepeat() {
        let lines = [
            LrcLine(text: "Intro", timeMs: 1_000),
            LrcLine(text: "Line 2", timeMs: 5_000),
            LrcLine(text: "Untimed gap", timeMs: -1),
            LrcLine(text: "Line 3", timeMs: 12_000)
        ]
        let index = LyricsIndex(lines: lines)
        XCTAssertNil(index.activeLineIndex(at: 500))
        XCTAssertEqual(index.activeLineIndex(at: 1_000), 0)
        XCTAssertEqual(index.activeLineIndex(at: 4_999), 0)
        XCTAssertEqual(index.activeLineIndex(at: 5_000), 1)
        XCTAssertEqual(index.activeLineIndex(at: 15_000), 3)
        XCTAssertEqual(index.nextTimestamp(after: 5_000), 12_000)
        XCTAssertNil(index.nextTimestamp(after: 12_000))

        // Select lines 0..1 -> A=1000, next timed is line 3 (12000), B = 12000 - 150 = 11850
        let ab1 = index.abRepeatRange(selectedIndices: [0, 1], durationMs: 30_000)
        XCTAssertEqual(ab1?.startMs, 1_000)
        XCTAssertEqual(ab1?.endMs, 11_850)

        // Select last line (3) -> A=12000, B = (30000 - 500) - 150 = 29350
        let ab2 = index.abRepeatRange(selectedIndices: [3], durationMs: 30_000)
        XCTAssertEqual(ab2?.startMs, 12_000)
        XCTAssertEqual(ab2?.endMs, 29_350)
    }
}
