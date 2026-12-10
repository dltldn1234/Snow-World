import AppKit
import Combine
import UniformTypeIdentifiers

struct CustomCharacter: Codable, Identifiable, Equatable {
    static let heights: ClosedRange<Double> = 50...200

    let id: String
    var height = 96.0
    var isFlipped = false
    var isShown = true
}

/// Characters made from the user's own pictures. They are kept in Application Support and never leave this Mac.
@MainActor
final class CharacterStore: ObservableObject {
    @Published private(set) var characters: [CustomCharacter] = []
    @Published private(set) var isImporting = false
    @Published private(set) var problem: String?
    private(set) var images: [String: CGImage] = [:]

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
            return SnowCharacter(id: character.id, size: CGSize(width: character.height * ratio, height: character.height))
        }
    }

    func add(_ urls: [URL]) async {
        isImporting = true
        problem = nil
        defer { isImporting = false }
        var failed: [String] = []
        for url in urls where url.isFileURL {
            let cutout = await Task.detached(priority: .userInitiated) {
                CharacterImage.load(url).flatMap(CharacterImage.cutout)
            }.value
            let character = CustomCharacter(id: UUID().uuidString)
            guard let cutout, let png = NSBitmapImageRep(cgImage: cutout).representation(using: .png, properties: [:]) else {
                failed.append(url.lastPathComponent)
                continue
            }
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try png.write(to: file(character.id), options: .atomic)
            } catch {
                failed.append(url.lastPathComponent)
                continue
            }
            images[character.id] = cutout
            characters.append(character)
            save()
        }
        if !failed.isEmpty { problem = "불러오지 못한 이미지: \(failed.joined(separator: ", "))" }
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
    }

    private func file(_ id: String) -> URL { folder.appendingPathComponent("\(id).png") }

    private func save() {
        do {
            try JSONEncoder().encode(characters).write(to: index, options: .atomic)
        } catch {
            problem = "캐릭터를 저장하지 못했어요: \(error.localizedDescription)"
        }
    }
}
