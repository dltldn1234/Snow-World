import AppKit
import XCTest

/// A character saved as one file and opened again, as a friend would.
@MainActor
final class CharacterShareTests: XCTestCase {
    private func emptyFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SnowWorldShare-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// A yellow face on a transparent background, so the cutout keeps it as it is.
    private func picture(width: Int = 120, height: Int = 160) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.systemYellow.setFill()
        NSBezierPath(ovalIn: NSRect(x: 5, y: 5, width: width - 10, height: height - 10)).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    private func write(_ json: String, in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent("friend.\(SharedCharacter.fileExtension)")
        try Data(json.utf8).write(to: file)
        return file
    }

    func testAnExportedCharacterComesBackWithItsPictureNameToneAndLines() async throws {
        let mine = CharacterStore(folder: try emptyFolder())
        let source = try emptyFolder().appendingPathComponent("usagi.png")
        try picture().write(to: source)
        await mine.add([source])
        var usagi = try XCTUnwrap(mine.characters.first)
        usagi.name = "우사기"
        usagi.tone = .shy
        usagi.lines = ["우라!", "하아?"]
        usagi.height = 140
        usagi.isFlipped = true
        mine.update(usagi)

        let file = try emptyFolder().appendingPathComponent("우사기.\(SharedCharacter.fileExtension)")
        mine.export(usagi, to: file)
        XCTAssertNil(mine.problem)

        let friends = CharacterStore(folder: try emptyFolder())
        await friends.add([file])
        XCTAssertNil(friends.problem)
        let arrived = try XCTUnwrap(friends.characters.first)
        XCTAssertNotEqual(arrived.id, usagi.id, "A new character of its own, so the same file can be opened twice")
        XCTAssertEqual(arrived, CustomCharacter(id: arrived.id, height: 140, isFlipped: true, name: "우사기", tone: .shy, lines: ["우라!", "하아?"]))
        let image = try XCTUnwrap(friends.images[arrived.id])
        let original = try XCTUnwrap(mine.images[usagi.id])
        XCTAssertEqual([image.width, image.height], [original.width, original.height], "The same picture, not cropped again")
        XCTAssertEqual(friends.visible.first?.lines, ["우라!", "하아?"])
    }

    func testTheFileIsPlainJSONThatTheWindowsVersionCanRead() throws {
        let shared = SharedCharacter(CustomCharacter(id: "A", name: "모모", tone: .cool, lines: ["흥"]), image: Data([1, 2, 3]))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: shared.data()) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["kind", "version", "name", "tone", "lines", "height", "isFlipped", "image"])
        XCTAssertEqual(object["kind"] as? String, "snow-world-character")
        XCTAssertEqual(object["tone"] as? String, "cool")
        XCTAssertEqual(object["image"] as? String, "AQID", "The picture is Base64")
    }

    func testOnlyTheKindAndPictureAreNeededAndEverythingElseIsTidied() async throws {
        let folder = try emptyFolder()
        let long = String(repeating: "가", count: 100)
        let file = try write("""
        {"kind":"snow-world-character","version":7,"image":"\(try picture().base64EncodedString())",
         "name":"  \(long)  ","tone":"pirate","lines":["  우라! ","",  "\(long)"],"height":9999,"extra":true}
        """, in: folder)
        let store = CharacterStore(folder: try emptyFolder())
        await store.add([file])
        let arrived = try XCTUnwrap(store.characters.first)
        XCTAssertEqual(arrived.name.count, CustomCharacter.nameLimit)
        XCTAssertEqual(arrived.tone, .basic)
        XCTAssertEqual(arrived.lines, ["우라!", String(repeating: "가", count: CustomCharacter.lineLimit)])
        XCTAssertEqual(arrived.height, CustomCharacter.heights.upperBound)
        XCTAssertFalse(arrived.isFlipped)

        let bare = try write(#"{"kind":"snow-world-character","image":"\#(try picture().base64EncodedString())"}"#, in: try emptyFolder())
        await store.add([bare])
        XCTAssertEqual(store.characters.count, 2)
        XCTAssertNil(store.problem)
    }

    func testOtherFilesAreRefusedWithoutLosingTheList() async throws {
        let folder = try emptyFolder()
        let store = CharacterStore(folder: folder)
        let wrongKind = try write(#"{"kind":"something-else","image":"\#(try picture().base64EncodedString())"}"#, in: try emptyFolder())
        let notAPicture = try write(#"{"kind":"snow-world-character","image":"\#(Data("hello".utf8).base64EncodedString())"}"#, in: try emptyFolder())
        let notJSON = try write("우라!", in: try emptyFolder())
        for file in [wrongKind, notAPicture, notJSON] {
            await store.add([file])
            XCTAssertTrue(store.characters.isEmpty)
            XCTAssertNotNil(store.problem)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".png") }, [])
    }
}
