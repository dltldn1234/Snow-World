import CoreGraphics

/// Short written exchanges between snowmen. Everything is local; nothing is generated or sent anywhere.
struct SnowmanChat {
    private(set) var isTalking = false

    private var speakers: [Int] = []
    private var lines: [ToneLine] = []
    private var nextLine = 0
    private var wait: CGFloat = 2.5
    private var newcomer: Int?
    private var unusedDialogues: [[String]] = []
    private var unusedThoughts: [String] = []
    private var unusedCharacterDialogues: [[String]] = []
    private var unusedToneDialogues: [[ToneLine]] = []

    mutating func update(_ dt: CGFloat, snowmen: inout [Snowman], busy: Set<Int>, random: inout SeededGenerator) {
        for index in snowmen.indices {
            guard var speech = snowmen[index].speech else { continue }
            speech.remaining -= dt
            snowmen[index].speech = speech.remaining > 0 ? speech : nil
        }
        if isTalking, speakers.contains(where: { id in busy.contains(id) || !snowmen.contains { $0.id == id } }) { stop(&snowmen, wait: 3) }

        wait -= dt
        guard wait <= 0 else { return }
        if isTalking { speakNextLine(&snowmen, random: &random) } else { begin(&snowmen, busy: busy, random: &random) }
    }

    /// Makes newly met snowmen greet each other soon.
    mutating func snowmanArrived(_ id: Int) {
        newcomer = id
        if !isTalking { wait = min(wait, 2.2) }
    }

    private mutating func stop(_ snowmen: inout [Snowman], wait: CGFloat) {
        for index in snowmen.indices { snowmen[index].isListening = false }
        isTalking = false
        speakers = []
        self.wait = wait
    }

    private mutating func begin(_ snowmen: inout [Snowman], busy: Set<Int>, random: inout SeededGenerator) {
        let available = snowmen.filter { !busy.contains($0.id) && $0.speech == nil && $0.age > 1 }.map(\.id)
        if let id = newcomer, let arrival = snowmen.first(where: { $0.id == id }), snowmen.count > 1, !busy.contains(id) {
            // Let it finish introducing itself, then whoever is nearest says hello.
            guard available.contains(id) else { wait = 0.4; return }
            newcomer = nil
            let host = snowmen.filter { $0.id != id && available.contains($0.id) }
                .min { abs($0.position.x - arrival.position.x) < abs($1.position.x - arrival.position.x) }
            if let host {
                let greeting: [ToneLine]?
                if !host.ownLines.isEmpty {
                    greeting = Self.smallTalk(random: &random)
                } else if host.tone != .basic {
                    greeting = Self.toneGreetings.randomElement(using: &random)
                } else {
                    greeting = Self.greetings.randomElement(using: &random)?.map { ToneLine($0) }
                }
                start(greeting ?? [], between: [host.id, id], &snowmen, random: &random)
                return
            }
        }
        guard let first = available.randomElement(using: &random) else { wait = 1; return }
        guard let second = available.filter({ $0 != first }).randomElement(using: &random) else {
            if unusedThoughts.isEmpty { unusedThoughts = Self.thoughts.shuffled(using: &random) }
            if let index = snowmen.firstIndex(where: { $0.id == first }) {
                snowmen[index].facing = 0
                let isCharacter = snowmen[index].character != nil
                snowmen[index].say(isCharacter ? snowmen[index].line(for: .thought, random: &random) : unusedThoughts.removeLast())
            }
            wait = .random(in: 8...16, using: &random)
            return
        }
        let pair = snowmen.filter { $0.id == first || $0.id == second }
        if pair.contains(where: { !$0.ownLines.isEmpty }) {
            start(Self.smallTalk(random: &random), between: [first, second], &snowmen, random: &random)
            return
        }
        if pair.contains(where: { $0.tone != .basic }) {
            if unusedToneDialogues.isEmpty { unusedToneDialogues = Self.toneDialogues.shuffled(using: &random) }
            start(unusedToneDialogues.removeLast(), between: [first, second], &snowmen, random: &random)
            return
        }
        // Most snowman talk is about being made of snow.
        if pair.contains(where: { $0.character != nil }) {
            if unusedCharacterDialogues.isEmpty { unusedCharacterDialogues = Self.characterDialogues.shuffled(using: &random) }
            start(unusedCharacterDialogues.removeLast().map { ToneLine($0) }, between: [first, second], &snowmen, random: &random)
            return
        }
        if unusedDialogues.isEmpty { unusedDialogues = Self.dialogues.shuffled(using: &random) }
        start(unusedDialogues.removeLast().map { ToneLine($0) }, between: [first, second], &snowmen, random: &random)
    }

    /// Fits around lines the user wrote: whoever has some says those instead.
    private static func smallTalk(random: inout SeededGenerator) -> [ToneLine] {
        Array(openers.shuffled(using: &random).prefix(1) + replies.shuffled(using: &random).prefix(2))
    }

    private mutating func start(_ dialogue: [ToneLine], between ids: [Int], _ snowmen: inout [Snowman], random: inout SeededGenerator) {
        speakers = ids
        lines = dialogue
        nextLine = 0
        isTalking = true
        speakNextLine(&snowmen, random: &random)
    }

    private mutating func speakNextLine(_ snowmen: inout [Snowman], random: inout SeededGenerator) {
        guard nextLine < lines.count,
              let speaker = snowmen.firstIndex(where: { $0.id == speakers[nextLine % 2] }),
              let listener = snowmen.firstIndex(where: { $0.id == speakers[(nextLine + 1) % 2] }) else {
            for index in snowmen.indices where speakers.contains(snowmen[index].id) { snowmen[index].cheer = Snowman.cheerDuration }
            stop(&snowmen, wait: .random(in: 3.5...7, using: &random))
            return
        }
        let direction: CGFloat = snowmen[listener].position.x >= snowmen[speaker].position.x ? 1 : -1
        snowmen[speaker].facing = direction
        snowmen[listener].facing = -direction
        snowmen[speaker].isListening = false
        snowmen[listener].isListening = true
        if let own = snowmen[speaker].ownLine(random: &random) {
            snowmen[speaker].say(own)
        } else {
            let tone = snowmen[speaker].tone
            var text = lines[nextLine][tone]
            // Calls the other by name now and then, but not in every sentence.
            if nextLine == 0, let name = snowmen[listener].character?.name, !name.isEmpty, Bool.random(using: &random) {
                text = tone.address(name) + text
            }
            snowmen[speaker].say(text)
        }
        wait = (snowmen[speaker].speech?.remaining ?? 2) + 0.35
        nextLine += 1
    }

    static let births = ["짠! 나 태어났어 🎉", "안녕! 눈사람이야 ⛄️", "우와~ 여기 어디야? 👀", "짜잔~ 반가워! 💙", "나 불렀어? 히히 😆", "뿅! 등장이요~ ✨"]
    static let unwrapped = ["짠! 선물은 바로 나야! 🎁", "산타 할아버지가 보냈어! 🎅", "메리 크리스마스~! 🎄", "후아~ 상자 안 답답했어! 😆", "열어 줘서 고마워! 💖", "서프라이즈~! 🎉"]
    static let lifted = ["어어~ 어디 가! 😳", "우와아 난다! 🪽", "살살 들어 줘~ 🥺", "높은 데는 무서워ㅠㅠ 😱", "비행기 태워 주는 거야? ✈️", "꺄~ 간지러워 ㅋㅋㅋ"]
    static let landed = ["휴~ 착륙 성공! 😮‍💨", "여기 전망 좋은데? 🤩", "엉덩이 쿵! 🍑", "한 번 더! 한 번 더! 🙌", "새집이다~! 🏠"]
    static let tossed = ["으아아 떨어진다! 😱", "흔들지 마아아~ 😵‍💫", "안 돼애애~! 🙀", "지진이야?! 🫨"]

    static let arrivals = ["나 왔어~! 👋", "슈우웅~ 간다! 🪂", "비켜 비켜~! 😆", "눈이다아아! ❄️", "받아 줘어~! 🙌"]

    /// Fit for anyone, snowman or not.
    static let characterDialogues: [[String]] = [
        ["눈 밟는 소리 좋다! 뽀드득~ 👣", "나도 밟아 볼래! 뽀드득!", "우리 지금 연주하는 거야? 🎶"],
        ["손 시려~ 🥶", "호~ 불어 줄게! 💨", "따뜻해졌어! 고마워 🥹"],
        ["배고프다~ 🤤", "붕어빵 먹을래? 🐟", "머리부터! 아니 꼬리부터! 😆"],
        ["산책 같이 할래? 🚶", "좋아! 어디까지 갈까?", "저~기 끝까지! 🏁"],
        ["눈 위에 그림 그렸어! 🎨", "우와 뭐야? 감자? 🥔", "너 그린 건데... 🥲", "아 완전 똑같다!! 😅"],
        ["오늘 기분 어때? 😊", "최고! 너 만나서! 💖", "꺄~ 심쿵 🫶"],
        ["핫초코 마시고 싶다~ ☕️", "마시멜로 동동 띄워서? 🤩", "세 개! 아니 다섯 개! 🙌"],
        ["여기 주인은 일만 하나 봐 💻", "쉬라고 말해 줄까?", "저기요! 물 한 잔 하고 해요~ 💧"],
        ["아까 하늘에서 떨어졌어 😵‍💫", "안 아파? 🥺", "눈이 폭신해서 괜찮아! ☁️"],
        ["저 화살표가 나 들어 올렸어! 🖱️", "재밌었겠다! 나도! 🙋", "줄 서세요~ ㅋㅋㅋ"],
        ["가위바위보 하자! ✊", "가위바위~ 보! 🖐️", "이겼다! 아니 졌다? 🤔"],
        ["별 진짜 예쁘다 ⭐️", "그거 눈송이야 ㅋㅋ ❄️", "더 예쁘네! 🤩"],
        ["나 잡아 봐라~! 🏃", "거기 서~! 💨", "헉헉... 휴전! 🏳️"],
        ["너랑 있으면 안 추워 💙", "나도! 신기하다~ ☺️", "우리 난로인가 봐! 🔥"],
        ["산타 봤어?! 🎅", "방금 슝~ 지나갔어! 🛷", "나도 태워 줘어~! 🙋"],
        ["폴더가 왜 이렇게 많아? 📁", "쉿! 정리 안 한 거야 🤫", "다 들리겠다 ㅋㅋㅋ"],
    ]

    static let characterThoughts = [
        "뽀드득뽀드득~ 👣", "산책 좋아! 🎶", "어디로 가 볼까? 🧭", "눈사람 만들어 줘! ⛄️", "코가 시려~ 🥶", "오늘 저녁 뭐 먹지? 🍜",
        "룰루랄라~ 🎵", "잠깐 쉬었다 가자~ 😌", "주인 파이팅! 📣", "우와 눈이다! ❄️", "심심해애~ 🫠", "멍~ 😶",
    ]

    static let greetings: [[String]] = [
        ["앗, 새 친구다! 안녕! 👋", "안녕! 나랑 놀아 줄 거야? 🥹", "당연하지! 오늘부터 친구야 💙"],
        ["어서 와! 기다렸어 🤗", "진짜? 나를? 😳", "응! 혼자는 심심했단 말이야~"],
        ["우와, 너 되게 동글동글하다! 😍", "헤헤, 너도 동글동글해! ⚪️", "우리 완전 닮았어 ㅋㅋㅋ"],
        ["반가워! 악수할래? 🤝", "좋아! 근데 손이 안 닿아 ㅠㅠ", "그럼 마음으로 악수! 💞"],
        ["헉 귀여운 애 왔다! 🫢", "나? 나 말하는 거야? ☺️", "그럼 너 말고 누구겠어!"],
        ["신입이야? 🧐", "네! 태어난 지 3초 됐어요! 🐣", "귀여워~ 내가 잘해 줄게!"],
    ]

    static let dialogues: [[String]] = [
        // 눈사람 농담
        ["있잖아, 비밀 하나 말해 줄까? 🤫", "뭔데 뭔데?! 👀", "나 사실... 눈이야 ❄️", "헉! 나도!! 😱"],
        ["코가 당근이네? 🥕", "너도 당근이야 ㅋㅋ", "그럼 우리 쌍둥이야?", "당근이지! 🥕🥕"],
        ["여름에 뭐 할 거야? ☀️", "쉿!! 그 단어 금지야 🙅", "앗 미안ㅋㅋㅋ"],
        ["나 좀 살찐 것 같지 않아? 🥺", "아냐~ 눈 쌓인 거야! ❄️", "역시 내 친구 🥹💙"],
        ["감기 걸린 것 같아 🤧", "열 나?! 🌡️", "열 나면 큰일 나지!! 🫠"],
        ["꿈이 뭐야? ✨", "얼음 조각상! 🧊", "오~ 완전 출세하겠는데? 😎"],
        ["나 잡아 봐라~! 🏃", "우리 다리 없잖아 ㅋㅋㅋ", "그럼 비긴 걸로! 🤝"],
        ["너 어디서 왔어? ☁️", "하늘에서! 너는?", "헐 나도! 우리 동네 친구네 😆"],
        // 먹는 얘기
        ["배고프다~ 🤤", "뭐 먹고 싶어?", "팥빙수! 🍧", "야 그거 거의 가족이야!! 😨"],
        ["눈송이 먹어 봤어? ❄️", "응! 바닐라 맛이야 🍦", "진짜? 난 구름 맛이던데! ☁️"],
        ["붕어빵 먹을래? 🐟", "뜨거워서 못 먹어 ㅠㅠ", "그럼 냄새만 킁킁~ 👃"],
        ["핫초코 마실래? ☕️", "그거 마시면 나 구멍 나! 🕳️", "앗! 아이스초코로 줄게 🧊"],
        ["떡볶이 vs 치킨! 🍗", "음~ 냉면! 🍜", "보기에 없잖아 ㅋㅋㅋ"],
        // 놀이
        ["가위바위보 하자! ✊", "가위바위~ 보! 🖐️", "우린 맨날 똑같이 내네 ㅋㅋ"],
        ["눈싸움할래? 😏", "우리 몸으로? 😨", "아ㅋㅋㅋ 취소 취소!"],
        ["하나 둘 셋 하면 웃기! 😐", "하나, 둘... 푸하하! 🤣", "아 벌써 웃으면 어떡해 ㅋㅋㅋ"],
        ["끝말잇기 하자! 눈사람! ⛄️", "람... 람... 람보르기니! 🏎️", "니... 니가 이겼다 🏳️"],
        ["숨바꼭질하자! 🙈", "좋아! 나 하얀 데 숨을게!", "여기 다 하얗잖아 ㅋㅋㅋ"],
        ["수수께끼! 세상에서 제일 추운 바다는? 🌊", "음~ 썰렁해! 🥶", "정답ㅋㅋㅋ 어떻게 알았어?!"],
        ["노래 불러 줄까? 🎤", "좋아좋아! 👏", "눈눈눈~ 눈사람~ 🎶", "앙코르! 앙코르! 🙌"],
        ["춤출래? 💃", "흔들흔들~ 🕺", "우와 너 좀 추는데?! 🔥"],
        // 다정한 말
        ["너 목도리 진짜 예쁘다! 🧣", "정말? 네 것도 귀여워! 💕", "우리 완전 멋쟁이야 😎"],
        ["네가 있어서 참 좋아 💙", "갑자기? 부끄럽게~ 🙈", "볼 빨개졌다 ㅋㅋ", "추워서 그래! 😳"],
        ["에취! 🤧", "괜찮아? 안아 줄까? 🫂", "응! 시원해서 좋다~ 😌"],
        ["졸려~ 😪", "내가 옆에 있을게, 자도 돼 🌙", "녹으면 깨워 줘~ 💤"],
        ["우리 오래오래 같이 있자 🥹", "좋아! 봄 올 때까지! 🌸", "봄아 천천히 와~! 🙏"],
        ["오늘 기분 어때? 😊", "최고! 너 만나서! 💖", "꺄~ 심쿵 🫶"],
        // 겨울
        ["오늘 눈 진짜 많이 온다! 🌨️", "친척들이 다 내려오네 ㅋㅋ", "인사는 언제 다 하지? 👋👋👋"],
        ["산타 봤어?! 🎅", "방금 슝~ 지나갔어! 🛷", "내 선물은?! 🎁", "착한 일 더 하래 ㅋㅋㅋ"],
        ["별 진짜 예쁘다 ⭐️", "그거 눈송이야 ㅋㅋ ❄️", "더 예쁘네! 🤩"],
        ["크리스마스 소원 빌었어? 🎄", "응! 안 녹게 해 주세요 🙏", "헐 나도 그거 빌었는데!"],
        ["루돌프 코는 왜 빨개? 🦌", "추워서? 🥶", "그럼 내 코는 왜 주황색이야? 🥕"],
        // 컴퓨터 위에서
        ["저 화살표 보여? 🖱️", "아까 나 굴려 준 손이야!", "엄마~~! 🥹"],
        ["여기 주인은 일만 하나 봐 💻", "쉬라고 말해 줄까?", "저기요! 물 한 잔 하고 해요~ 💧"],
        ["저 창은 따뜻해 보인다 🔥", "절대 들어가지 마! 🙅", "왜? 앗, 우리 눈사람이지 ㅋㅋ"],
        ["창이 흔들리면 어떡해? 😨", "꽉 잡아! 💪", "우리 손 나뭇가지인데?! 🌿"],
        ["폴더가 왜 이렇게 많아? 📁", "쉿! 정리 안 한 거야 🤫", "다 들리겠다 ㅋㅋㅋ"],
        ["인터넷 빠르다~ 🚀", "우리도 검색해 볼까? 🔍", "'안 녹는 법' 검색! ⌨️"],
        ["주인 멋있지 않아? 😎", "응! 우리를 만들었잖아 ✨", "파이팅~! 📣💙"],
    ]

    static let thoughts = [
        "친구 있으면 좋겠다~ 🥺", "눈덩이 세 개만 더 쌓아 줘! ⛄️", "오늘 날씨 최고! ❄️", "룰루랄라~ 🎶", "여기 시원하고 좋다~ 😌",
        "내 코 먹으면 안 돼! 🥕", "잠깐 쉬었다 할까? ☕️", "심심해애~ 🫠", "나 좀 귀여운 듯? 😎", "멍~ 😶", "하나, 둘, 하나, 둘! 🏋️",
        "주인 파이팅! 📣", "눈송이 세는 중... 백스물하나! 🔢", "누가 나 불렀나? 👂",
    ]
}
