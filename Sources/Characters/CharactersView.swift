import SwiftUI
import UniformTypeIdentifiers

/// Where the user adds pictures and decides how their characters look.
struct CharactersView: View {
    @ObservedObject var store: CharacterStore
    @State private var isChoosing = false
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if store.characters.isEmpty { placeholder } else { list }
            Divider()
            HStack {
                if store.isImporting { ProgressView().controlSize(.small) }
                Text(store.problem ?? "이미지와 대사는 이 Mac에만 저장돼요.")
                    .font(.callout)
                    .foregroundStyle(store.problem == nil ? Color.secondary : Color.red)
                    .lineLimit(2)
                Spacer()
                Button("이미지나 캐릭터 추가…") { isChoosing = true }
                    .help("사진이나 그림, 또는 친구에게 받은 .\(SharedCharacter.fileExtension) 파일")
                    .keyboardShortcut("o")
                    .disabled(store.isImporting)
            }
            .padding(14)
        }
        .frame(minWidth: 460, minHeight: 340)
        .overlay {
            if isTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(4) }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image, .snowCharacter], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { add(urls) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            add(files)
            return !files.isEmpty
        } isTargeted: { isTargeted = $0 }
    }

    private func add(_ urls: [URL]) {
        guard !urls.isEmpty, !store.isImporting else { return }
        Task { await store.add(urls) }
    }

    private var placeholder: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.badge.plus").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("좋아하는 캐릭터를 데려오세요").font(.title3.bold())
            Text("이미지를 여기로 끌어다 놓거나 아래에서 추가하세요.\n배경이 있으면 자동으로 지워요.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        List(store.characters) { CharacterRow(store: store, character: $0) }
    }
}

private struct CharacterRow: View {
    let store: CharacterStore
    let character: CustomCharacter
    /// Kept as typed. The store gets a tidied copy, which would otherwise swallow spaces and new lines while typing.
    @State private var name: String
    @State private var text: String
    @State private var showsLines: Bool

    init(store: CharacterStore, character: CustomCharacter) {
        self.store = store
        self.character = character
        _name = State(initialValue: character.name)
        _text = State(initialValue: character.lines.joined(separator: "\n"))
        _showsLines = State(initialValue: !character.lines.isEmpty)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let image = store.images[character.id] {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(x: character.isFlipped ? -1 : 1)
                    .frame(width: 72, height: 72)
                    .padding(6)
                    .background(Color(red: 0.13, green: 0.24, blue: 0.4), in: RoundedRectangle(cornerRadius: 10))
                    .opacity(character.isShown ? 1 : 0.45)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    TextField("이름", text: $name, prompt: Text("이름"))
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: name) { change(\.name, to: CustomCharacter.clean(name: $0)) }
                    Picker("말투", selection: binding(\.tone)) {
                        ForEach(CharacterTone.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .fixedSize()
                    .disabled(!character.lines.isEmpty)
                    .help(character.lines.isEmpty ? "혼잣말과 대화의 말투예요." : "직접 쓴 대사가 있으면 그 대사만 말해요.")
                }
                HStack {
                    Toggle("바탕화면에 표시", isOn: binding(\.isShown))
                    Spacer()
                    Toggle("좌우 반전", isOn: binding(\.isFlipped))
                        .help("걷는 방향과 반대쪽을 보면 켜세요.")
                }
                Slider(value: binding(\.height), in: CustomCharacter.heights) { Text("크기") }
                // A DisclosureGroup would become part of the list's own outline, which does not open here.
                Button {
                    finishTyping { showsLines.toggle() }
                } label: {
                    Label("직접 쓴 대사", systemImage: showsLines ? "chevron.down" : "chevron.right").contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(showsLines ? "펼침" : "접힘")
                if showsLines { lines }
            }
            VStack(spacing: 10) {
                Button { finishTyping(then: export) } label: { Image(systemName: "square.and.arrow.up") }
                    .help("파일로 내보내기: 친구가 Snow World에서 열면 이름, 말투, 대사까지 그대로 와요.")
                    .accessibilityLabel("캐릭터 내보내기")
                Button(role: .destructive) { store.remove(character) } label: { Image(systemName: "trash") }
                    .help("삭제")
                    .accessibilityLabel("캐릭터 삭제")
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 6)
        // Not on the editor, which may be folded away by the same click that finishes the text.
        .onChange(of: text) { change(\.lines, to: CustomCharacter.lines(from: $0)) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in finishTyping() }
    }

    /// A Korean syllable still being composed is not part of the text yet and would be lost.
    private func finishTyping(then next: @escaping () -> Void = {}) {
        // Not right away: SwiftUI undoes changes to the text made while it handles an event.
        DispatchQueue.main.async {
            for case let editor as NSTextView in NSApp.windows.map(\.firstResponder) where editor.hasMarkedText() { editor.unmarkText() }
            next()
        }
    }

    private func export() {
        // The latest from the store, with lines typed a moment ago.
        guard let latest = store.characters.first(where: { $0.id == character.id }) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.snowCharacter]
        panel.nameFieldStringValue = "\(latest.name.isEmpty ? "내 캐릭터" : latest.name).\(SharedCharacter.fileExtension)"
        panel.message = "이미지와 이름, 말투, 대사를 파일 하나에 담아요."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        store.export(latest, to: url)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextEditor(text: $text)
                .font(.body)
                .frame(height: 72)
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.secondary.opacity(0.35)) }
                .accessibilityLabel("직접 쓴 대사")
            Text("한 줄에 하나씩, \(CustomCharacter.lineLimit)자까지 적어요. 적으면 이 대사만 말해요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }

    private func change<Value>(_ path: WritableKeyPath<CustomCharacter, Value>, to value: Value) {
        // The row may be a moment behind the store, so start from what is saved.
        guard var changed = store.characters.first(where: { $0.id == character.id }) else { return }
        changed[keyPath: path] = value
        store.update(changed)
    }

    private func binding<Value>(_ path: WritableKeyPath<CustomCharacter, Value>) -> Binding<Value> {
        Binding(get: { character[keyPath: path] }, set: { change(path, to: $0) })
    }
}

private extension CharacterTone {
    var title: String {
        switch self {
        case .basic: return "기본"
        case .polite: return "공손하게"
        case .cool: return "시크하게"
        case .shy: return "수줍게"
        }
    }
}
