import Foundation

/// How a character speaks when the user wrote no lines for it. The raw values are saved with the character.
enum CharacterTone: String, Codable, CaseIterable {
    case basic, polite, cool, shy
}

/// Moments a character comments on by itself, outside a conversation.
enum CharacterMoment: CaseIterable {
    case arrival, lifted, landed, tossed, thought
    /// Became a giant, was too heavy to lift, saw someone else become one, and shrank back.
    case grown, heavy, amazed, shrunk
}

/// One line of a conversation, worded for whoever ends up saying it.
struct ToneLine {
    let basic, polite, cool, shy: String

    init(_ basic: String, polite: String, cool: String, shy: String) {
        self.basic = basic
        self.polite = polite
        self.cool = cool
        self.shy = shy
    }

    init(_ text: String) { self.init(text, polite: text, cool: text, shy: text) }

    subscript(tone: CharacterTone) -> String {
        switch tone {
        case .basic: return basic
        case .polite: return polite
        case .cool: return cool
        case .shy: return shy
        }
    }
}

extension Snowman {
    /// Lines the user wrote. If there are any, it never says anything else.
    var ownLines: [String] { character?.lines ?? [] }
    var tone: CharacterTone { character?.tone ?? .basic }

    /// One of its own lines, a different one from last time if it has several.
    func ownLine(random: inout SeededGenerator) -> String? {
        ownLines.filter { $0 != lastLine }.randomElement(using: &random) ?? ownLines.first
    }

    func line(for moment: CharacterMoment, random: inout SeededGenerator) -> String {
        if let own = ownLine(random: &random) { return own }
        var lines = tone.lines(for: moment)
        if moment == .arrival, let name = character?.name, !name.isEmpty { lines.append(tone.introduction(name)) }
        return lines.randomElement(using: &random) ?? ""
    }
}

extension CharacterTone {
    func introduction(_ name: String) -> String {
        switch self {
        case .basic: return "\(name) 등장~! ✨"
        case .polite: return "\(name), 인사드려요! 🙇"
        case .cool: return "\(name) 등장 😎"
        case .shy: return "저기... \(name) 왔어... 👉👈"
        }
    }

    /// Calls someone by name at the start of a sentence, with the particle that fits a Korean name.
    func address(_ name: String) -> String {
        switch self {
        case .polite: return "\(name) 님, "
        case .cool: return "\(name), "
        case .basic, .shy:
            guard let last = name.precomposedStringWithCanonicalMapping.unicodeScalars.last, (0xAC00...0xD7A3).contains(last.value) else { return "\(name), " }
            return name + ((last.value - 0xAC00) % 28 == 0 ? "야, " : "아, ")
        }
    }

    func lines(for moment: CharacterMoment) -> [String] {
        switch (self, moment) {
        case (.basic, .arrival): return SnowmanChat.arrivals
        case (.basic, .lifted): return SnowmanChat.lifted
        case (.basic, .landed): return SnowmanChat.landed
        case (.basic, .tossed): return SnowmanChat.tossed
        case (.basic, .thought): return SnowmanChat.characterThoughts
        case (.basic, .grown): return ["흐읍… 커졌다! ⛄️", "나 대왕 눈사람이야! 👑", "우와, 다 작아 보여! 👀", "쿵! 쿵! 대왕 등장! 🦶"]
        case (.basic, .heavy): return ["끄응… 나 너무 무거워! 🏋️", "꿈쩍도 안 하지롱~ 😝", "대왕은 못 들어! 👑"]
        case (.basic, .amazed): return ["대왕 눈사람이다! 😱", "우와아, 엄청 커! 🤩", "올려다보니 고개 아파… 👀", "나도 커지고 싶다! 🙌"]
        case (.basic, .shrunk): return ["어? 다시 작아졌다! 🫢", "휴~ 원래대로! 😮‍💨", "재밌었다! 또 해 줘! 🙌"]

        case (.polite, .arrival): return ["안녕하세요! 저 왔어요 👋", "실례합니다~ 내려갈게요! 🪂", "잘 부탁드려요! 😊", "눈 구경하러 왔어요 ❄️"]
        case (.polite, .lifted): return ["어머, 어디로 가나요? 😳", "살살 부탁드려요~ 🥺", "우와, 저 날고 있어요! 🪽", "높은 곳은 조금 무서워요 😱"]
        case (.polite, .landed): return ["무사히 도착했어요! 😮‍💨", "여기 전망이 참 좋네요 🤩", "폭신해서 괜찮아요 ☁️"]
        case (.polite, .tossed): return ["어어, 떨어져요~! 😱", "흔들지 말아 주세요~ 😵‍💫", "지진인가요?! 🫨"]
        case (.polite, .grown): return ["어머, 제가 커졌어요! 😳", "대왕이 되었답니다 👑", "높은 곳에서 인사드려요! 👋"]
        case (.polite, .heavy): return ["죄송해요, 지금은 무거워요 🙏", "들기 힘드실 거예요 🏋️", "이대로 있을게요 😊"]
        case (.polite, .amazed): return ["어머나, 엄청 크시네요! 😱", "우와, 대왕님이세요! 👑", "올려다보니 목이 아파요 👀"]
        case (.polite, .shrunk): return ["원래대로 돌아왔어요! 😊", "즐거운 경험이었어요 ✨", "다시 작아졌네요 🫢"]
        case (.polite, .thought):
            return ["눈이 참 예쁘네요 ❄️", "산책하기 좋은 날이에요 🎶", "오늘도 수고 많으세요! 📣", "물 한 잔 드세요~ 💧", "잠깐 쉬었다 갈게요 😌", "따뜻한 차가 생각나요 🍵"]

        case (.cool, .arrival): return ["왔다 😎", "나 불렀어? 🧊", "비켜, 내려간다 🪂", "눈 오네 ❄️"]
        case (.cool, .lifted): return ["뭐야, 내려놔 😑", "나 무겁다? 🧊", "...나쁘지 않네 🪽", "어디 가는데? 🤨"]
        case (.cool, .landed): return ["착지 완벽했지? 😎", "이 정도쯤이야 🧊", "여기 괜찮네 👍", "하나도 안 아파 😑"]
        case (.cool, .tossed): return ["어, 잠깐만 😨", "야, 흔들지 마 😑", "이건 예상 못 했는데 🫨"]
        case (.cool, .grown): return ["커졌다 😎", "이게 진짜 나지 👑", "다 작네 🧊"]
        case (.cool, .heavy): return ["못 들걸? 😏", "무겁다고 했지 🧊", "꿈쩍도 안 해 😑"]
        case (.cool, .amazed): return ["...좀 크네 😳", "뭐야, 저거 🤨", "나보다 크잖아 😑"]
        case (.cool, .shrunk): return ["...끝났네 🧊", "뭐, 재밌었어 😎", "원래 크기가 편하지 😑"]
        case (.cool, .thought):
            return ["조용하니 좋네 🧊", "좀 걷지 뭐 👣", "안 추워, 진짜로 🥶", "일 적당히 해 💻", "별로 안 심심해 😑", "눈 좀 예쁘네 ❄️"]

        case (.shy, .arrival): return ["저기... 안녕 👉👈", "나, 나 왔어... ☺️", "와도 되는 거 맞지? 🥺", "조용히 내려갈게... 🪂"]
        case (.shy, .lifted): return ["히익, 어디 가...? 😳", "무, 무서워... 🥺", "다들 쳐다보잖아... 🙈", "살살 들어 줘... 👉👈"]
        case (.shy, .landed): return ["휴... 살았다 😮‍💨", "아무도 못 봤겠지...? 🙈", "여기 있어도 돼? 🥺", "조금 재밌었어... ☺️"]
        case (.shy, .tossed): return ["꺄아, 떨어져...! 😱", "흐, 흔들려어... 😵‍💫", "누, 누가 좀 잡아 줘...! 🙀"]
        case (.shy, .grown): return ["히익, 너무 커졌어...! 🙈", "다, 다들 쳐다봐... 👉👈", "커지니까 부끄러워... 😳"]
        case (.shy, .heavy): return ["무, 무거워서 미안... 🥺", "지금은 못 들어... 👉👈", "그냥 여기 있을게... 🙈"]
        case (.shy, .amazed): return ["으, 엄청 커... 😳", "무, 무서워... 🙀", "멋지다... 🥺"]
        case (.shy, .shrunk): return ["휴... 작아졌다 😮‍💨", "아무도 못 봤지...? 🙈", "조금 재밌었어... ☺️"]
        case (.shy, .thought):
            return ["누가 말 걸어 주면 좋겠다... 🥺", "살금살금... 👣", "눈 예쁘다... ❄️", "나 여기 있는데... 👉👈", "작게 응원할게... 📣", "혼자 흥얼흥얼... 🎵"]
        }
    }
}

extension SnowmanChat {
    /// Used as soon as one of the two has a tone of its own. Both sides exist in every tone, so any pair makes sense.
    static let toneDialogues: [[ToneLine]] = [
        [
            ToneLine("산책 같이 할래? 🚶", polite: "같이 산책하실래요? 🚶", cool: "걸을 건데, 올래? 🚶", shy: "가, 같이 걸을래...? 👉👈"),
            ToneLine("좋아! 어디까지 갈까?", polite: "좋아요! 어디까지 갈까요?", cool: "그래, 어디까지?", shy: "응... 어디까지 가?"),
            ToneLine("저~기 끝까지! 🏁", polite: "저기 끝까지 가 봐요! 🏁", cool: "끝까지 🏁", shy: "저기 조용한 데까지... 🏁"),
        ],
        [
            ToneLine("손 시려~ 🥶", polite: "손이 조금 시리네요 🥶", cool: "손 시린 거 아니거든 🥶", shy: "손이 시려... 🥶"),
            ToneLine("호~ 불어 줄게! 💨", polite: "제가 호~ 불어 드릴게요 💨", cool: "이리 줘 봐 💨", shy: "호... 해 줄까? 💨"),
            ToneLine("따뜻해졌어! 고마워 🥹", polite: "따뜻해졌어요, 감사해요 🥹", cool: "...고맙다 😳", shy: "따뜻해... 고마워 ☺️"),
        ],
        [
            ToneLine("배고프다~ 🤤", polite: "슬슬 배가 고프네요 🤤", cool: "배고프네 😑", shy: "배에서 소리 났어... 🙈"),
            ToneLine("붕어빵 먹을래? 🐟", polite: "붕어빵 드실래요? 🐟", cool: "붕어빵 있는데 🐟", shy: "부, 붕어빵 나눠 줄까? 🐟"),
            ToneLine("좋아! 난 머리부터! 😆", polite: "감사해요! 저는 꼬리부터요 😊", cool: "하나만 줘 봐 😎", shy: "반만... 같이 먹자 ☺️"),
        ],
        [
            ToneLine("오늘 기분 어때? 😊", polite: "오늘 기분 어떠세요? 😊", cool: "기분 어때? 🧊", shy: "오늘... 기분 괜찮아? 🥺"),
            ToneLine("최고! 너 만나서! 💖", polite: "만나서 정말 좋아요! 💖", cool: "뭐, 너 있으니까 괜찮네 😎", shy: "너 봐서... 좋아 🙈"),
            ToneLine("꺄~ 심쿵 🫶", polite: "어머, 설레네요 🫶", cool: "...갑자기 뭐야 😳", shy: "나, 나도... ☺️"),
        ],
        [
            ToneLine("별 진짜 예쁘다 ⭐️", polite: "별이 참 예쁘네요 ⭐️", cool: "별 떴네 ⭐️", shy: "저기... 별 예쁘다 ⭐️"),
            ToneLine("그거 눈송이야 ㅋㅋ ❄️", polite: "그건 눈송이예요 ㅎㅎ ❄️", cool: "눈송이거든 ❄️", shy: "그거... 눈송이 같아 ❄️"),
            ToneLine("더 예쁘네! 🤩", polite: "그래서 더 예쁘네요! 🤩", cool: "알고 있었어 😑", shy: "부, 부끄러워... 🙈"),
        ],
        [
            ToneLine("여기 주인은 일만 하나 봐 💻", polite: "여기 주인분은 일만 하시네요 💻", cool: "주인 또 일하네 💻", shy: "주인, 안 힘들까...? 💻"),
            ToneLine("쉬라고 말해 줄까?", polite: "쉬시라고 말씀드릴까요?", cool: "쉬라고 해", shy: "네가 말해 주면 안 돼...? 👉👈"),
            ToneLine("저기요! 물 한 잔 하고 해요~ 💧", polite: "물 한 잔 드시고 하세요~ 💧", cool: "야, 물 마시고 해 💧", shy: "저기... 물 마시고 해... 💧"),
        ],
        [
            ToneLine("산타 봤어?! 🎅", polite: "산타 할아버지 보셨어요? 🎅", cool: "산타 봤냐? 🎅", shy: "호, 혹시 산타 봤어? 🎅"),
            ToneLine("방금 슝~ 지나갔어! 🛷", polite: "방금 슝~ 지나가셨어요! 🛷", cool: "방금 갔는데 🛷", shy: "방금... 슝 하고 갔어 🛷"),
            ToneLine("나도 태워 줘어~! 🙋", polite: "저도 태워 주세요~! 🙋", cool: "나도 좀 태워 주지 😑", shy: "인사하고 싶었는데... 🥲"),
        ],
        [
            ToneLine("핫초코 마시고 싶다~ ☕️", polite: "핫초코 한 잔 마시고 싶네요 ☕️", cool: "핫초코 당기네 ☕️", shy: "핫초코... 마시고 싶다 ☕️"),
            ToneLine("마시멜로 동동 띄워서? 🤩", polite: "마시멜로도 띄울까요? 😊", cool: "마시멜로는 필수지 😎", shy: "마시멜로도... 넣을까? ☺️"),
            ToneLine("세 개! 아니 다섯 개! 🙌", polite: "저는 두 개 부탁드려요! 🙌", cool: "다섯 개 넣어 🧊", shy: "나, 나는 세 개... 👉👈"),
        ],
    ]

    /// A character with a tone welcomes a new snowman.
    static let toneGreetings: [[ToneLine]] = [
        [
            ToneLine("앗, 새 친구다! 안녕! 👋", polite: "어머, 새로 오셨군요! 안녕하세요 👋", cool: "새로 왔냐? 👋", shy: "아, 안녕...? 👋"),
            ToneLine("안녕! 나랑 놀아 줄 거야? 🥹"),
            ToneLine("당연하지! 오늘부터 친구야 💙", polite: "그럼요! 친하게 지내요 💙", cool: "뭐, 놀아 주지 😎", shy: "응... 나도 놀고 싶었어 ☺️"),
        ],
        [
            ToneLine("어서 와! 기다렸어 🤗", polite: "어서 오세요! 기다렸어요 🤗", cool: "왔네, 기다렸잖아 🧊", shy: "와, 와 줬구나... 기다렸어 🥹"),
            ToneLine("진짜? 나를? 😳"),
            ToneLine("응! 혼자는 심심했단 말이야~", polite: "네! 혼자는 심심했거든요 😊", cool: "심심했던 건 아니고 😑", shy: "응... 혼자는 쓸쓸했어 👉👈"),
        ],
    ]

    /// Said to someone who only speaks the user's own lines, which can be about anything.
    static let openers: [ToneLine] = [
        ToneLine("오늘 기분 어때? 😊", polite: "오늘 기분 어떠세요? 😊", cool: "기분 어때? 🧊", shy: "오늘... 기분 괜찮아? 🥺"),
        ToneLine("뭐 하고 있었어? 👀", polite: "뭐 하고 계셨어요? 👀", cool: "뭐 하냐? 👀", shy: "뭐 하고 있어...? 👀"),
        ToneLine("눈 오니까 어때? ❄️", polite: "눈 오니까 어떠세요? ❄️", cool: "눈 오는데, 어때? ❄️", shy: "눈 오는 거... 좋아해? ❄️"),
        ToneLine("한마디 해 줘! 🎤", polite: "한 말씀 부탁드려요! 🎤", cool: "한마디 해 봐 🎤", shy: "목소리... 듣고 싶어 🎤"),
    ]

    static let replies: [ToneLine] = [
        ToneLine("ㅋㅋㅋ 역시 너답다! 😆", polite: "후후, 역시 멋지세요! 😆", cool: "너답네 😎", shy: "헤헤... 너답다 ☺️"),
        ToneLine("맞아 맞아! 👏", polite: "맞아요, 맞아요! 👏", cool: "인정 👍", shy: "나, 나도 그렇게 생각해... 👏"),
        ToneLine("오~ 그 말 마음에 들어! 🤩", polite: "그 말씀 참 좋네요! 🤩", cool: "오, 좀 하는데? 🤨", shy: "그 말... 좋다 💙"),
        ToneLine("우와, 나도 따라 할래! 🙌", polite: "저도 따라 해 볼래요! 🙌", cool: "나도 할 줄 알거든 🧊", shy: "나도... 따라 해도 돼? 👉👈"),
        ToneLine("너랑 얘기하면 재밌어 💙", polite: "이야기 나누니 즐거워요 💙", cool: "심심하진 않네 😑", shy: "너랑 얘기하니까 좋다... 🙈"),
    ]
}
