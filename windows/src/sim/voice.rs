//! How characters speak. The sentences come from `Sources/Simulation/CharacterVoice.swift`; keep both in step.

use super::{lines, Random, Snowman};
use serde::{Deserialize, Serialize};

/// How a character speaks when the user wrote no lines for it. The names are saved with the character.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Tone {
    #[default]
    Basic,
    Polite,
    Cool,
    Shy,
}

/// Moments a character comments on by itself, outside a conversation.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Moment {
    Arrival,
    Lifted,
    Landed,
    Tossed,
    Thought,
    /// Became a giant, was too heavy to lift, saw someone else become one, and shrank back.
    Grown,
    Heavy,
    Amazed,
    Shrunk,
}

/// One line of a conversation, worded for whoever ends up saying it, in the order of `Tone::ALL`.
pub type ToneLine = [&'static str; 4];

impl Tone {
    pub const ALL: [Tone; 4] = [Tone::Basic, Tone::Polite, Tone::Cool, Tone::Shy];

    pub fn title(self) -> &'static str {
        ["기본", "공손하게", "시크하게", "수줍게"][self as usize]
    }

    pub fn introduction(self, name: &str) -> String {
        match self {
            Tone::Basic => format!("{name} 등장~! ✨"),
            Tone::Polite => format!("{name}, 인사드려요! 🙇"),
            Tone::Cool => format!("{name} 등장 😎"),
            Tone::Shy => format!("저기... {name} 왔어... 👉👈"),
        }
    }

    /// Calls someone by name at the start of a sentence, with the particle that fits a Korean name.
    pub fn address(self, name: &str) -> String {
        let ends_in_consonant = match name.chars().last().map_or(0, |c| c as u32) {
            last @ 0xAC00..=0xD7A3 => Some((last - 0xAC00) % 28 != 0),
            // Syllables stored as separate letters.
            0x1161..=0x11A7 => Some(false),
            0x11A8..=0x11FF => Some(true),
            _ => None,
        };
        match (self, ends_in_consonant) {
            (Tone::Polite, _) => format!("{name} 님, "),
            (Tone::Cool, _) | (_, None) => format!("{name}, "),
            (_, Some(false)) => format!("{name}야, "),
            (_, Some(true)) => format!("{name}아, "),
        }
    }

    pub fn lines(self, moment: Moment) -> &'static [&'static str] {
        match (self, moment) {
            (Tone::Basic, Moment::Arrival) => lines::ARRIVALS,
            (Tone::Basic, Moment::Lifted) => lines::LIFTED,
            (Tone::Basic, Moment::Landed) => lines::LANDED,
            (Tone::Basic, Moment::Tossed) => lines::TOSSED,
            (Tone::Basic, Moment::Grown) => &["흐읍… 커졌다! ⛄️", "나 대왕 눈사람이야! 👑", "우와, 다 작아 보여! 👀", "쿵! 쿵! 대왕 등장! 🦶"],
            (Tone::Basic, Moment::Heavy) => &["끄응… 나 너무 무거워! 🏋️", "꿈쩍도 안 하지롱~ 😝", "대왕은 못 들어! 👑"],
            (Tone::Basic, Moment::Amazed) => &["대왕 눈사람이다! 😱", "우와아, 엄청 커! 🤩", "올려다보니 고개 아파… 👀", "나도 커지고 싶다! 🙌"],
            (Tone::Basic, Moment::Shrunk) => &["어? 다시 작아졌다! 🫢", "휴~ 원래대로! 😮‍💨", "재밌었다! 또 해 줘! 🙌"],
            (Tone::Basic, Moment::Thought) => lines::CHARACTER_THOUGHTS,
            (Tone::Polite, Moment::Arrival) => &[
                "안녕하세요! 저 왔어요 👋",
                "실례합니다~ 내려갈게요! 🪂",
                "잘 부탁드려요! 😊",
                "눈 구경하러 왔어요 ❄️",
            ],
            (Tone::Polite, Moment::Lifted) => &[
                "어머, 어디로 가나요? 😳",
                "살살 부탁드려요~ 🥺",
                "우와, 저 날고 있어요! 🪽",
                "높은 곳은 조금 무서워요 😱",
            ],
            (Tone::Polite, Moment::Landed) => &[
                "무사히 도착했어요! 😮‍💨",
                "여기 전망이 참 좋네요 🤩",
                "폭신해서 괜찮아요 ☁️",
            ],
            (Tone::Polite, Moment::Tossed) => &[
                "어어, 떨어져요~! 😱",
                "흔들지 말아 주세요~ 😵‍💫",
                "지진인가요?! 🫨",
            ],
            (Tone::Polite, Moment::Grown) => &["어머, 제가 커졌어요! 😳", "대왕이 되었답니다 👑", "높은 곳에서 인사드려요! 👋"],
            (Tone::Polite, Moment::Heavy) => &["죄송해요, 지금은 무거워요 🙏", "들기 힘드실 거예요 🏋️", "이대로 있을게요 😊"],
            (Tone::Polite, Moment::Amazed) => &["어머나, 엄청 크시네요! 😱", "우와, 대왕님이세요! 👑", "올려다보니 목이 아파요 👀"],
            (Tone::Polite, Moment::Shrunk) => &["원래대로 돌아왔어요! 😊", "즐거운 경험이었어요 ✨", "다시 작아졌네요 🫢"],
            (Tone::Polite, Moment::Thought) => &[
                "눈이 참 예쁘네요 ❄️",
                "산책하기 좋은 날이에요 🎶",
                "오늘도 수고 많으세요! 📣",
                "물 한 잔 드세요~ 💧",
                "잠깐 쉬었다 갈게요 😌",
                "따뜻한 차가 생각나요 🍵",
            ],
            (Tone::Cool, Moment::Arrival) => &[
                "왔다 😎",
                "나 불렀어? 🧊",
                "비켜, 내려간다 🪂",
                "눈 오네 ❄️",
            ],
            (Tone::Cool, Moment::Lifted) => &[
                "뭐야, 내려놔 😑",
                "나 무겁다? 🧊",
                "...나쁘지 않네 🪽",
                "어디 가는데? 🤨",
            ],
            (Tone::Cool, Moment::Landed) => &[
                "착지 완벽했지? 😎",
                "이 정도쯤이야 🧊",
                "여기 괜찮네 👍",
                "하나도 안 아파 😑",
            ],
            (Tone::Cool, Moment::Tossed) => &[
                "어, 잠깐만 😨",
                "야, 흔들지 마 😑",
                "이건 예상 못 했는데 🫨",
            ],
            (Tone::Cool, Moment::Grown) => &["커졌다 😎", "이게 진짜 나지 👑", "다 작네 🧊"],
            (Tone::Cool, Moment::Heavy) => &["못 들걸? 😏", "무겁다고 했지 🧊", "꿈쩍도 안 해 😑"],
            (Tone::Cool, Moment::Amazed) => &["...좀 크네 😳", "뭐야, 저거 🤨", "나보다 크잖아 😑"],
            (Tone::Cool, Moment::Shrunk) => &["...끝났네 🧊", "뭐, 재밌었어 😎", "원래 크기가 편하지 😑"],
            (Tone::Cool, Moment::Thought) => &[
                "조용하니 좋네 🧊",
                "좀 걷지 뭐 👣",
                "안 추워, 진짜로 🥶",
                "일 적당히 해 💻",
                "별로 안 심심해 😑",
                "눈 좀 예쁘네 ❄️",
            ],
            (Tone::Shy, Moment::Arrival) => &[
                "저기... 안녕 👉👈",
                "나, 나 왔어... ☺️",
                "와도 되는 거 맞지? 🥺",
                "조용히 내려갈게... 🪂",
            ],
            (Tone::Shy, Moment::Lifted) => &[
                "히익, 어디 가...? 😳",
                "무, 무서워... 🥺",
                "다들 쳐다보잖아... 🙈",
                "살살 들어 줘... 👉👈",
            ],
            (Tone::Shy, Moment::Landed) => &[
                "휴... 살았다 😮‍💨",
                "아무도 못 봤겠지...? 🙈",
                "여기 있어도 돼? 🥺",
                "조금 재밌었어... ☺️",
            ],
            (Tone::Shy, Moment::Tossed) => &[
                "꺄아, 떨어져...! 😱",
                "흐, 흔들려어... 😵‍💫",
                "누, 누가 좀 잡아 줘...! 🙀",
            ],
            (Tone::Shy, Moment::Grown) => &["히익, 너무 커졌어...! 🙈", "다, 다들 쳐다봐... 👉👈", "커지니까 부끄러워... 😳"],
            (Tone::Shy, Moment::Heavy) => &["무, 무거워서 미안... 🥺", "지금은 못 들어... 👉👈", "그냥 여기 있을게... 🙈"],
            (Tone::Shy, Moment::Amazed) => &["으, 엄청 커... 😳", "무, 무서워... 🙀", "멋지다... 🥺"],
            (Tone::Shy, Moment::Shrunk) => &["휴... 작아졌다 😮‍💨", "아무도 못 봤지...? 🙈", "조금 재밌었어... ☺️"],
            (Tone::Shy, Moment::Thought) => &[
                "누가 말 걸어 주면 좋겠다... 🥺",
                "살금살금... 👣",
                "눈 예쁘다... ❄️",
                "나 여기 있는데... 👉👈",
                "작게 응원할게... 📣",
                "혼자 흥얼흥얼... 🎵",
            ],
        }
    }
}

impl Snowman {
    /// Lines the user wrote. If there are any, it never says anything else.
    pub fn own_lines(&self) -> &[String] {
        self.character.as_ref().map_or(&[], |c| &c.lines)
    }

    pub fn tone(&self) -> Tone {
        self.character.as_ref().map_or(Tone::Basic, |c| c.tone)
    }

    /// One of its own lines, a different one from last time if it has several.
    pub fn own_line(&self, random: &mut Random) -> Option<String> {
        let fresh: Vec<&String> = self.own_lines().iter().filter(|l| **l != self.last_line).collect();
        if fresh.is_empty() {
            return self.own_lines().first().cloned();
        }
        Some(fresh[random.index(fresh.len())].clone())
    }

    pub fn line(&self, moment: Moment, random: &mut Random) -> String {
        if let Some(own) = self.own_line(random) {
            return own;
        }
        let known = self.tone().lines(moment);
        let name = self.character.as_ref().map_or("", |c| &c.name);
        let introduces = moment == Moment::Arrival && !name.is_empty();
        let choice = random.index(known.len() + introduces as usize);
        known.get(choice).map_or_else(|| self.tone().introduction(name), |line| line.to_string())
    }
}

/// Used as soon as one of the two has a tone of its own. Both sides exist in every tone, so any pair makes sense.
pub const TONE_DIALOGUES: &[&[ToneLine]] = &[
    &[
        [
            "산책 같이 할래? 🚶",
            "같이 산책하실래요? 🚶",
            "걸을 건데, 올래? 🚶",
            "가, 같이 걸을래...? 👉👈",
        ],
        [
            "좋아! 어디까지 갈까?",
            "좋아요! 어디까지 갈까요?",
            "그래, 어디까지?",
            "응... 어디까지 가?",
        ],
        [
            "저~기 끝까지! 🏁",
            "저기 끝까지 가 봐요! 🏁",
            "끝까지 🏁",
            "저기 조용한 데까지... 🏁",
        ],
    ],
    &[
        [
            "손 시려~ 🥶",
            "손이 조금 시리네요 🥶",
            "손 시린 거 아니거든 🥶",
            "손이 시려... 🥶",
        ],
        [
            "호~ 불어 줄게! 💨",
            "제가 호~ 불어 드릴게요 💨",
            "이리 줘 봐 💨",
            "호... 해 줄까? 💨",
        ],
        [
            "따뜻해졌어! 고마워 🥹",
            "따뜻해졌어요, 감사해요 🥹",
            "...고맙다 😳",
            "따뜻해... 고마워 ☺️",
        ],
    ],
    &[
        [
            "배고프다~ 🤤",
            "슬슬 배가 고프네요 🤤",
            "배고프네 😑",
            "배에서 소리 났어... 🙈",
        ],
        [
            "붕어빵 먹을래? 🐟",
            "붕어빵 드실래요? 🐟",
            "붕어빵 있는데 🐟",
            "부, 붕어빵 나눠 줄까? 🐟",
        ],
        [
            "좋아! 난 머리부터! 😆",
            "감사해요! 저는 꼬리부터요 😊",
            "하나만 줘 봐 😎",
            "반만... 같이 먹자 ☺️",
        ],
    ],
    &[
        [
            "오늘 기분 어때? 😊",
            "오늘 기분 어떠세요? 😊",
            "기분 어때? 🧊",
            "오늘... 기분 괜찮아? 🥺",
        ],
        [
            "최고! 너 만나서! 💖",
            "만나서 정말 좋아요! 💖",
            "뭐, 너 있으니까 괜찮네 😎",
            "너 봐서... 좋아 🙈",
        ],
        [
            "꺄~ 심쿵 🫶",
            "어머, 설레네요 🫶",
            "...갑자기 뭐야 😳",
            "나, 나도... ☺️",
        ],
    ],
    &[
        [
            "별 진짜 예쁘다 ⭐️",
            "별이 참 예쁘네요 ⭐️",
            "별 떴네 ⭐️",
            "저기... 별 예쁘다 ⭐️",
        ],
        [
            "그거 눈송이야 ㅋㅋ ❄️",
            "그건 눈송이예요 ㅎㅎ ❄️",
            "눈송이거든 ❄️",
            "그거... 눈송이 같아 ❄️",
        ],
        [
            "더 예쁘네! 🤩",
            "그래서 더 예쁘네요! 🤩",
            "알고 있었어 😑",
            "부, 부끄러워... 🙈",
        ],
    ],
    &[
        [
            "여기 주인은 일만 하나 봐 💻",
            "여기 주인분은 일만 하시네요 💻",
            "주인 또 일하네 💻",
            "주인, 안 힘들까...? 💻",
        ],
        [
            "쉬라고 말해 줄까?",
            "쉬시라고 말씀드릴까요?",
            "쉬라고 해",
            "네가 말해 주면 안 돼...? 👉👈",
        ],
        [
            "저기요! 물 한 잔 하고 해요~ 💧",
            "물 한 잔 드시고 하세요~ 💧",
            "야, 물 마시고 해 💧",
            "저기... 물 마시고 해... 💧",
        ],
    ],
    &[
        [
            "산타 봤어?! 🎅",
            "산타 할아버지 보셨어요? 🎅",
            "산타 봤냐? 🎅",
            "호, 혹시 산타 봤어? 🎅",
        ],
        [
            "방금 슝~ 지나갔어! 🛷",
            "방금 슝~ 지나가셨어요! 🛷",
            "방금 갔는데 🛷",
            "방금... 슝 하고 갔어 🛷",
        ],
        [
            "나도 태워 줘어~! 🙋",
            "저도 태워 주세요~! 🙋",
            "나도 좀 태워 주지 😑",
            "인사하고 싶었는데... 🥲",
        ],
    ],
    &[
        [
            "핫초코 마시고 싶다~ ☕️",
            "핫초코 한 잔 마시고 싶네요 ☕️",
            "핫초코 당기네 ☕️",
            "핫초코... 마시고 싶다 ☕️",
        ],
        [
            "마시멜로 동동 띄워서? 🤩",
            "마시멜로도 띄울까요? 😊",
            "마시멜로는 필수지 😎",
            "마시멜로도... 넣을까? ☺️",
        ],
        [
            "세 개! 아니 다섯 개! 🙌",
            "저는 두 개 부탁드려요! 🙌",
            "다섯 개 넣어 🧊",
            "나, 나는 세 개... 👉👈",
        ],
    ],
];

/// A character with a tone welcomes a new snowman.
pub const TONE_GREETINGS: &[&[ToneLine]] = &[
    &[
        [
            "앗, 새 친구다! 안녕! 👋",
            "어머, 새로 오셨군요! 안녕하세요 👋",
            "새로 왔냐? 👋",
            "아, 안녕...? 👋",
        ],
        [
            "안녕! 나랑 놀아 줄 거야? 🥹",
            "안녕! 나랑 놀아 줄 거야? 🥹",
            "안녕! 나랑 놀아 줄 거야? 🥹",
            "안녕! 나랑 놀아 줄 거야? 🥹",
        ],
        [
            "당연하지! 오늘부터 친구야 💙",
            "그럼요! 친하게 지내요 💙",
            "뭐, 놀아 주지 😎",
            "응... 나도 놀고 싶었어 ☺️",
        ],
    ],
    &[
        [
            "어서 와! 기다렸어 🤗",
            "어서 오세요! 기다렸어요 🤗",
            "왔네, 기다렸잖아 🧊",
            "와, 와 줬구나... 기다렸어 🥹",
        ],
        [
            "진짜? 나를? 😳",
            "진짜? 나를? 😳",
            "진짜? 나를? 😳",
            "진짜? 나를? 😳",
        ],
        [
            "응! 혼자는 심심했단 말이야~",
            "네! 혼자는 심심했거든요 😊",
            "심심했던 건 아니고 😑",
            "응... 혼자는 쓸쓸했어 👉👈",
        ],
    ],
];

/// Said to someone who only speaks the user's own lines, which can be about anything.
pub const OPENERS: &[ToneLine] = &[
    [
        "오늘 기분 어때? 😊",
        "오늘 기분 어떠세요? 😊",
        "기분 어때? 🧊",
        "오늘... 기분 괜찮아? 🥺",
    ],
    [
        "뭐 하고 있었어? 👀",
        "뭐 하고 계셨어요? 👀",
        "뭐 하냐? 👀",
        "뭐 하고 있어...? 👀",
    ],
    [
        "눈 오니까 어때? ❄️",
        "눈 오니까 어떠세요? ❄️",
        "눈 오는데, 어때? ❄️",
        "눈 오는 거... 좋아해? ❄️",
    ],
    [
        "한마디 해 줘! 🎤",
        "한 말씀 부탁드려요! 🎤",
        "한마디 해 봐 🎤",
        "목소리... 듣고 싶어 🎤",
    ],
];

/// What comes after such a line.
pub const REPLIES: &[ToneLine] = &[
    [
        "ㅋㅋㅋ 역시 너답다! 😆",
        "후후, 역시 멋지세요! 😆",
        "너답네 😎",
        "헤헤... 너답다 ☺️",
    ],
    [
        "맞아 맞아! 👏",
        "맞아요, 맞아요! 👏",
        "인정 👍",
        "나, 나도 그렇게 생각해... 👏",
    ],
    [
        "오~ 그 말 마음에 들어! 🤩",
        "그 말씀 참 좋네요! 🤩",
        "오, 좀 하는데? 🤨",
        "그 말... 좋다 💙",
    ],
    [
        "우와, 나도 따라 할래! 🙌",
        "저도 따라 해 볼래요! 🙌",
        "나도 할 줄 알거든 🧊",
        "나도... 따라 해도 돼? 👉👈",
    ],
    [
        "너랑 얘기하면 재밌어 💙",
        "이야기 나누니 즐거워요 💙",
        "심심하진 않네 😑",
        "너랑 얘기하니까 좋다... 🙈",
    ],
];
