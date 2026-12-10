import CoreGraphics

/// Short written exchanges between snowmen. Everything is local; nothing is generated or sent anywhere.
struct SnowmanChat {
    private(set) var isTalking = false

    private var speakers: [Int] = []
    private var lines: [String] = []
    private var nextLine = 0
    private var wait: CGFloat = 2.5
    private var unusedDialogues: [[String]] = []
    private var unusedThoughts: [String] = []

    mutating func update(_ dt: CGFloat, snowmen: inout [Snowman], busy: Set<Int>, random: inout SeededGenerator) {
        for index in snowmen.indices {
            guard var speech = snowmen[index].speech else { continue }
            speech.remaining -= dt
            snowmen[index].speech = speech.remaining > 0 ? speech : nil
        }
        if isTalking, speakers.contains(where: { id in busy.contains(id) || !snowmen.contains { $0.id == id } }) { stop(wait: 4) }

        wait -= dt
        guard wait <= 0 else { return }
        if isTalking { speakNextLine(&snowmen, random: &random) } else { begin(&snowmen, busy: busy, random: &random) }
    }

    /// Makes newly met snowmen greet each other soon.
    mutating func snowmanArrived() { if !isTalking { wait = min(wait, 2.2) } }

    private mutating func stop(wait: CGFloat) {
        isTalking = false
        speakers = []
        self.wait = wait
    }

    private mutating func begin(_ snowmen: inout [Snowman], busy: Set<Int>, random: inout SeededGenerator) {
        let available = snowmen.filter { !busy.contains($0.id) && $0.speech == nil && $0.age > 1 }.map(\.id)
        guard let first = available.randomElement(using: &random) else { wait = 2; return }
        guard let second = available.filter({ $0 != first }).randomElement(using: &random) else {
            if unusedThoughts.isEmpty { unusedThoughts = Self.thoughts.shuffled(using: &random) }
            if let index = snowmen.firstIndex(where: { $0.id == first }) {
                snowmen[index].facing = 0
                snowmen[index].say(unusedThoughts.removeLast())
            }
            wait = .random(in: 12...24, using: &random)
            return
        }
        if unusedDialogues.isEmpty { unusedDialogues = Self.dialogues.shuffled(using: &random) }
        speakers = [first, second]
        lines = unusedDialogues.removeLast()
        nextLine = 0
        isTalking = true
        speakNextLine(&snowmen, random: &random)
    }

    private mutating func speakNextLine(_ snowmen: inout [Snowman], random: inout SeededGenerator) {
        guard nextLine < lines.count,
              let speaker = snowmen.firstIndex(where: { $0.id == speakers[nextLine % 2] }),
              let listener = snowmen.firstIndex(where: { $0.id == speakers[(nextLine + 1) % 2] }) else {
            stop(wait: .random(in: 6...14, using: &random))
            return
        }
        let direction: CGFloat = snowmen[listener].position.x >= snowmen[speaker].position.x ? 1 : -1
        snowmen[speaker].facing = direction
        snowmen[listener].facing = -direction
        snowmen[speaker].say(lines[nextLine])
        wait = (snowmen[speaker].speech?.remaining ?? 2) + 0.35
        nextLine += 1
    }

    static let births = ["짠! 나 태어났어!", "안녕! 눈사람이야!", "우와, 여기 어디야?", "짜잔~ 반가워!"]
    static let lifted = ["어어, 어디 가!", "우와, 난다!", "살살 들어 줘!", "높은 데는 무서워…"]
    static let landed = ["휴, 착륙 성공!", "여기 전망 좋은데?", "다음엔 살살 부탁해."]
    static let tossed = ["으아아 떨어진다!", "흔들지 마아아!", "안 돼애애~!"]

    static let dialogues: [[String]] = [
        ["안녕! 너도 방금 만들어졌어?", "응! 아직 몸이 좀 차가워.", "우린 원래 차가워.", "아, 맞네."],
        ["코가 당근이네?", "너도 당근이야.", "그럼 우리 쌍둥이야?", "당근이지!"],
        ["오늘 눈 진짜 많이 온다.", "그러게, 친척들이 다 내려오네.", "인사는 언제 다 하지?"],
        ["여름에 뭐 할 거야?", "…그 얘긴 하지 말자.", "미안."],
        ["저 화살표 보여?", "아까 나를 굴린 손이야.", "우리 엄마네!"],
        ["산타 봤어?", "방금 지나간 것 같은데?", "선물은?", "바빠 보이더라."],
        ["나 좀 살찐 것 같지 않아?", "눈이 쌓인 거야.", "역시 넌 좋은 친구야."],
        ["여기 주인은 일만 하나 봐.", "쉬라고 말해 줄까?", "저기요! 물 한 잔 마시고 해요!"],
        ["저 창문은 따뜻해 보여.", "절대 들어가지 마.", "왜?", "우리 눈사람이잖아."],
        ["눈싸움할래?", "우리 몸으로?", "…취소할게."],
        ["별이 참 예쁘다.", "그거 눈송이야.", "더 예쁘네."],
        ["꿈이 뭐야?", "얼음 조각상!", "오, 출세하겠네."],
        ["창이 흔들리면 어떡하지?", "꽉 잡아!", "우리 손이 나뭇가지인데?"],
        ["배고프다.", "뭐 먹고 싶어?", "팥빙수.", "그거 거의 가족이야."],
        ["감기 걸린 것 같아.", "열 나?", "열 나면 큰일 나지!"],
        ["우리 오래오래 여기 있자.", "좋아. 봄이 올 때까지!", "봄은 천천히 오라고 하자."],
    ]

    static let thoughts = [
        "친구가 있으면 좋겠다…", "눈덩이 세 개만 더 쌓아 줄래?", "오늘 날씨 최고!", "룰루랄라~",
        "여기 시원하고 좋다.", "누가 내 코 먹으면 안 되는데.", "잠깐 쉬어 가는 건 어때?", "조금 심심한걸.",
    ]
}
