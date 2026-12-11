import AppKit
import Combine
import UniformTypeIdentifiers

struct CustomCharacter: Codable, Identifiable, Equatable {
    static let heights: ClosedRange<Double> = 50...200
    static let nameLimit = 20
    /// More than this would not fit in a speech bubble.
    static let lineLimit = 60

    let id: String
    var height = 96.0
    var isFlipped = false
    var isShown = true
    var name = ""
    var tone = CharacterTone.basic
    /// What it says instead of the built-in lines.
    var lines: [String] = []

    static func clean(name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(nameLimit))
    }

    /// One line of text becomes one thing to say.
    static func lines(from text: String) -> [String] {
        text.components(separatedBy: .newlines).compactMap {
            let line = $0.trimmingCharacters(in: .whitespaces).prefix(lineLimit)
            return line.isEmpty ? nil : String(line)
        }
    }
}

extension CustomCharacter {
    /// Files from before a field existed, or with a tone this version does not know, must still load.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try saved.decode(String.self, forKey: .id))
        height = (try? saved.decode(Double.self, forKey: .height)) ?? height
        isFlipped = (try? saved.decode(Bool.self, forKey: .isFlipped)) ?? isFlipped
        isShown = (try? saved.decode(Bool.self, forKey: .isShown)) ?? isShown
        name = (try? saved.decode(String.self, forKey: .name)) ?? name
        tone = (try? saved.decode(CharacterTone.self, forKey: .tone)) ?? tone
        lines = (try? saved.decode([String].self, forKey: .lines)) ?? lines
    }
}

extension UTType {
    static let snowCharacter = UTType(exportedAs: "com.dltldn1234.snowworld.character", conformingTo: .data)
}

/// A character as one file, to give to a friend: its picture, name, tone and lines.
/// JSON with the picture as Base64 PNG, so that the Windows version can read it too.
struct SharedCharacter: Codable, Equatable {
    static let fileExtension = "snowcharacter"
    static let kind = "snow-world-character"
    /// Far more than a character needs; a bigger file is not one of ours.
    static let maxBytes = 20_000_000

    var kind = SharedCharacter.kind
    var version = 1
    var name = ""
    var tone = CharacterTone.basic
    var lines: [String] = []
    var height = 96.0
    var isFlipped = false
    var image: Data

    init(_ character: CustomCharacter, image: Data) {
        name = character.name
        tone = character.tone
        lines = character.lines
        height = character.height
        isFlipped = character.isFlipped
        self.image = image
    }

    /// Only the kind and the picture are needed; anything else missing or unknown falls back to its default.
    init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        guard try saved.decode(String.self, forKey: .kind) == Self.kind else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: saved, debugDescription: "Not a Snow World character")
        }
        image = try saved.decode(Data.self, forKey: .image)
        version = (try? saved.decode(Int.self, forKey: .version)) ?? version
        name = (try? saved.decode(String.self, forKey: .name)) ?? name
        tone = (try? saved.decode(CharacterTone.self, forKey: .tone)) ?? tone
        lines = (try? saved.decode([String].self, forKey: .lines)) ?? lines
        height = (try? saved.decode(Double.self, forKey: .height)) ?? height
        isFlipped = (try? saved.decode(Bool.self, forKey: .isFlipped)) ?? isFlipped
    }

    static func read(_ url: URL) -> SharedCharacter? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SharedCharacter.self, from: data)
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// What it becomes on this Mac, tidied as if typed here.
    func character(id: String) -> CustomCharacter {
        var character = CustomCharacter(id: id)
        character.name = CustomCharacter.clean(name: name)
        character.tone = tone
        character.lines = CustomCharacter.lines(from: lines.joined(separator: "\n"))
        if height.isFinite { character.height = min(max(height, CustomCharacter.heights.lowerBound), CustomCharacter.heights.upperBound) }
        character.isFlipped = isFlipped
        return character
    }
}

/// Characters made from the user's own pictures. They are kept in Application Support and never leave this Mac.
@MainActor
final class CharacterStore: ObservableObject {
    @Published private(set) var characters: [CustomCharacter] = []
    @Published private(set) var isImporting = false
    @Published private(set) var problem: String?
    private(set) var images: [String: CGImage] = [:]
    /// The sharper picture of the one character drawn big, loaded only while it is.
    private var large: (id: String, image: CGImage?)?

    private let folder: URL
    private var index: URL { folder.appendingPathComponent("characters.json") }

    init(folder: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.folder = folder ?? support.appendingPathComponent("Snow World/Characters", isDirectory: true)
        guard let data = try? Data(contentsOf: index), let saved = try? JSONDecoder().decode([CustomCharacter].self, from: data) else { return }
        for character in saved { images[character.id] = CharacterImage.load(file(character.id)) }
        characters = saved.filter { images[$0.id] != nil }
    }

    /// The ones to show, sized for the desktop.
    var visible: [SnowCharacter] {
        characters.filter(\.isShown).compactMap { character in
            guard let image = images[character.id], image.height > 0 else { return nil }
            let ratio = min(max(Double(image.width) / Double(image.height), 0.25), 3)
            return SnowCharacter(
                id: character.id, size: CGSize(width: character.height * ratio, height: character.height),
                name: character.name, tone: character.tone, lines: character.lines
            )
        }
    }

    /// Pictures become new characters; `.snowcharacter` files come back with their name, tone and lines.
    func add(_ urls: [URL]) async {
        isImporting = true
        problem = nil
        defer { isImporting = false }
        var failed: [String] = []
        for url in urls where url.isFileURL {
            let id = UUID().uuidString
            var character = CustomCharacter(id: id)
            let picture: @Sendable () -> CGImage?
            if url.pathExtension.lowercased() == SharedCharacter.fileExtension {
                guard let shared = SharedCharacter.read(url) else {
                    failed.append(url.lastPathComponent)
                    continue
                }
                character = shared.character(id: id)
                let png = shared.image
                picture = { CharacterImage.load(png, maxPixels: CharacterImage.largePixels) }
            } else {
                picture = { CharacterImage.load(url, maxPixels: CharacterImage.largePixels) }
            }
            let (cutout, sharp) = await Task.detached(priority: .userInitiated) { () -> (CGImage?, CGImage?) in
                let sharp = picture().flatMap(CharacterImage.cutout)
                return (sharp.flatMap { CharacterImage.shrunk($0, to: CharacterImage.maxPixels) }, sharp)
            }.value
            guard let cutout, let png = NSBitmapImageRep(cgImage: cutout).representation(using: .png, properties: [:]) else {
                failed.append(url.lastPathComponent)
                continue
            }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try png.write(to: file(character.id), options: .atomic)
                if let sharp, sharp.width > cutout.width,
                   let large = NSBitmapImageRep(cgImage: sharp).representation(using: .png, properties: [:]) {
                    try large.write(to: largeFile(character.id), options: .atomic)
                }
            } catch {
                failed.append(url.lastPathComponent)
                continue
            }
            images[character.id] = cutout
            characters.append(character)
            save()
        }
        if !failed.isEmpty { problem = "불러오지 못한 파일: \(failed.joined(separator: ", "))" }
    }

    /// One file holding the character, with its sharpest picture.
    func shared(_ character: CustomCharacter) -> SharedCharacter? {
        guard let image = (try? Data(contentsOf: largeFile(character.id))) ?? (try? Data(contentsOf: file(character.id))) else { return nil }
        return SharedCharacter(character, image: image)
    }

    func export(_ character: CustomCharacter, to url: URL) {
        problem = nil
        do {
            guard let shared = shared(character) else { throw CocoaError(.fileReadNoSuchFile) }
            try shared.data().write(to: url, options: .atomic)
        } catch {
            problem = "캐릭터를 내보내지 못했어요: \(error.localizedDescription)"
        }
    }

    func update(_ character: CustomCharacter) {
        guard let position = characters.firstIndex(where: { $0.id == character.id }), characters[position] != character else { return }
        characters[position] = character
        save()
    }

    /// Moves the app's copy to the Trash. The picture it was made from is not touched.
    func remove(_ character: CustomCharacter) {
        characters.removeAll { $0.id == character.id }
        images[character.id] = nil
        save()
        try? FileManager.default.trashItem(at: file(character.id), resultingItemURL: nil)
        try? FileManager.default.trashItem(at: largeFile(character.id), resultingItemURL: nil)
    }

    /// The picture to draw. Characters added before sharper copies were kept just use the everyday one.
    func image(_ id: String, isLarge: Bool) -> CGImage? {
        guard isLarge else {
            if large?.id == id { large = nil }
            return images[id]
        }
        if large?.id != id { large = (id, CharacterImage.load(largeFile(id), maxPixels: CharacterImage.largePixels)) }
        return large?.image ?? images[id]
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).png") }
    private func largeFile(_ id: String) -> URL { folder.appendingPathComponent("\(id)-large.png") }

    private func save() {
        do {
            try JSONEncoder().encode(characters).write(to: index, options: .atomic)
        } catch {
            problem = "캐릭터를 저장하지 못했어요: \(error.localizedDescription)"
        }
    }
}
