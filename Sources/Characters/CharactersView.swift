import SwiftUI

/// Where the user adds pictures and decides how their characters look.
struct CharactersView: View {
    static let windowID = "characters"

    @ObservedObject var store: CharacterStore
    @State private var isChoosing = false
    @State private var isTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            if store.characters.isEmpty { placeholder } else { list }
            Divider()
            HStack {
                if store.isImporting { ProgressView().controlSize(.small) }
                Text(store.problem ?? "이미지는 이 Mac에만 저장돼요.")
                    .font(.callout)
                    .foregroundStyle(store.problem == nil ? Color.secondary : Color.red)
                    .lineLimit(2)
                Spacer()
                Button("이미지 추가…") { isChoosing = true }
                    .keyboardShortcut("o")
                    .disabled(store.isImporting)
            }
            .padding(14)
        }
        .frame(minWidth: 460, minHeight: 340)
        .overlay {
            if isTargeted { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(4) }
        }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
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
        List(store.characters) { character in
            HStack(spacing: 14) {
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
                    HStack {
                        Toggle("바탕화면에 표시", isOn: binding(character, \.isShown))
                        Spacer()
                        Toggle("좌우 반전", isOn: binding(character, \.isFlipped))
                            .help("걷는 방향과 반대쪽을 보면 켜세요.")
                    }
                    Slider(value: binding(character, \.height), in: CustomCharacter.heights) { Text("크기") }
                }
                Button(role: .destructive) { store.remove(character) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .help("삭제")
                    .accessibilityLabel("캐릭터 삭제")
            }
            .padding(.vertical, 6)
        }
    }

    private func binding<Value>(_ character: CustomCharacter, _ path: WritableKeyPath<CustomCharacter, Value>) -> Binding<Value> {
        Binding(get: { character[keyPath: path] }, set: { value in
            var changed = character
            changed[keyPath: path] = value
            store.update(changed)
        })
    }
}
