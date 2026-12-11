<p align="center">
  <img src="docs/images/banner.svg" alt="Snow World: 창 위에 눈이 쌓이고, 눈사람이 말을 거는 겨울 바탕화면" width="100%">
</p>

<p align="center">
  <a href="https://github.com/dltldn1234/Snow-World/actions/workflows/macos.yml"><img src="https://github.com/dltldn1234/Snow-World/actions/workflows/macos.yml/badge.svg?branch=dev" alt="macOS 빌드 상태"></a>
  <a href="https://github.com/dltldn1234/Snow-World/actions/workflows/windows.yml"><img src="https://github.com/dltldn1234/Snow-World/actions/workflows/windows.yml/badge.svg?branch=dev" alt="Windows 빌드 상태"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-0C447C?logo=apple&logoColor=white" alt="macOS 13 이상">
  <img src="https://img.shields.io/badge/Windows-10%20%7C%2011-185FA5" alt="Windows 10, 11">
  <img src="https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/Rust-Direct2D-6b4a3a?logo=rust&logoColor=white" alt="Rust">
</p>

<p align="center">
  <a href="#-무엇을-할-수-있나요">기능</a> ·
  <a href="#-macos">macOS</a> ·
  <a href="#-windows">Windows</a> ·
  <a href="#-두-버전의-차이">차이</a> ·
  <a href="#-개인정보">개인정보</a> ·
  <a href="#-함께-만들기">함께 만들기</a>
</p>

Snow World는 평소 쓰는 바탕화면에 겨울을 데려오는 앱입니다. 눈이 열어 둔 창 위에 쌓이고, 창을 흔들면 털려 떨어집니다. 눈을 굴려 눈사람을 만들면 눈사람끼리 이야기를 나눕니다.

## ❄️ 무엇을 할 수 있나요

| | |
|---|---|
| 🌨️ **쌓이는 눈** | 창 윗면, Dock이나 작업 표시줄, 바탕화면 아이콘, 화면 바닥에 눈이 쌓입니다. 창을 옮기면 눈도 따라오고, 세게 흔들면 털립니다. |
| ☃️ **눈사람 만들기** | 쌓인 눈을 누른 채 쓸면 눈덩이가 굴러가며 커집니다. 세 개를 쌓으면 눈사람이 되고, 높은 데서 떨어뜨리면 부서집니다. |
| 💬 **눈사람의 대화** | 눈사람이 둘 이상이면 말풍선으로 수다를 떱니다. |
| 🎅 **산타와 선물** | 가끔 산타가 지나가며 낙하산 선물을 떨어뜨립니다. 선물을 클릭하면 눈사람이 튀어나옵니다. |
| 🐰 **내 캐릭터** | 좋아하는 이미지를 넣으면 눈 위를 걸어 다니고, 마우스로 집어 옮길 수 있습니다. 이름과 말투를 정하거나 "우라!"처럼 직접 쓴 대사만 말하게 할 수도 있습니다. |
| 📌 **사이드 패널** | 화면 왼쪽 손잡이를 누르면 내 캐릭터와 눈 설정을 열 수 있습니다. |
| 🥚 **숨겨진 비밀** | 눈사람이나 캐릭터를 아주 빠르게 여러 번 눌러 보세요. |
| 🔄 **자동 업데이트** | 새 버전이 나오면 저절로 받아 바꾸고 다시 켜집니다. |

눈은 사용 중인 창 뒤로 내리고, 눈이 없는 곳의 클릭은 그대로 아래 앱에 전달됩니다. 전체 화면 앱을 쓰는 동안에는 눈이 숨습니다.

## 🍎 macOS

### [⬇️ SnowWorld.zip 내려받기](https://github.com/dltldn1234/Snow-World/releases/latest/download/SnowWorld.zip)

macOS 13 이상의 애플 실리콘과 인텔 Mac에서 모두 실행됩니다.

1. 압축을 풀고 `SnowWorld.app`을 `응용 프로그램` 폴더로 옮깁니다.
2. 앱을 엽니다. 공증을 받지 않은 앱이라 처음에는 열리지 않을 수 있습니다. 그러면 시스템 설정의 **개인정보 보호 및 보안**에서 **그래도 열기**를 누르세요.
3. 메뉴 막대에 눈송이 아이콘이 생기면 실행된 것입니다. `응용 프로그램` 폴더에서 실행하면 로그인할 때 자동으로 실행됩니다.

- **권한:** 창, Dock, 위젯에는 권한 없이도 눈이 쌓입니다. 바탕화면 폴더와 파일에도 쌓이게 하려면 시스템 설정의 **개인정보 보호 및 보안 > 손쉬운 사용**에서 Snow World를 허용하세요. 새 버전으로 바꾼 뒤 아이콘에 눈이 쌓이지 않으면, 목록에서 Snow World를 껐다 켜 주세요.
- **캐릭터 저장 위치:** `~/Library/Application Support/Snow World/Characters`
- **확인한 환경:** 디스플레이가 하나인 Mac. 여러 디스플레이에서는 아직 확인하지 못했습니다.

직접 빌드하려면 Xcode와 [Tuist](https://tuist.dev)가 필요합니다. 열린 Xcode에서 `SnowWorld` 스킴을 실행하세요.

```sh
git clone https://github.com/dltldn1234/Snow-World.git
cd Snow-World
tuist generate
```

## 🪟 Windows

<p align="center">
  <img src="docs/images/windows.png" alt="Windows 11에서 메모장과 작업 표시줄에 눈이 쌓이고, 산타가 지나가고, 눈사람과 캐릭터가 서 있는 화면" width="720">
</p>

### [⬇️ SnowWorld.exe 내려받기](https://github.com/dltldn1234/Snow-World/releases/latest/download/SnowWorld.exe)

64비트 Windows 10 또는 11에서 설치 없이 실행됩니다. 지난 버전은 [릴리스](https://github.com/dltldn1234/Snow-World/releases)에 있습니다.

- **처음 실행할 때:** 서명하지 않은 앱이라 "Windows의 PC 보호" 창이 뜰 수 있습니다. 이 저장소에서 받은 파일이 맞다면 **추가 정보 > 실행**을 누르세요.
- **끄기와 설정:** 작업 표시줄 오른쪽의 눈송이 아이콘을 클릭하세요. Windows를 켤 때 자동으로 실행하는 설정은 **눈 설정**에 있고, 기본은 꺼져 있습니다.
- **겨울 배경화면:** **눈 설정**에서 적용하고, **원래대로**를 누르면 쓰던 배경으로 돌아갑니다.
- **노트북:** 배터리를 쓰는 동안 움직임이 적으면 화면을 덜 자주 그려 전력을 아낍니다.
- **캐릭터 저장 위치:** `%APPDATA%\Snow World\Characters`
- **확인한 환경:** GitHub Actions의 Windows 가상 컴퓨터. LG 그램을 포함한 실제 노트북에서는 아직 확인하지 못했습니다.

직접 빌드하려면 [Rust](https://rustup.rs)와 Visual Studio Build Tools(C++)가 필요합니다. 실행 파일은 `target\release\SnowWorld.exe`에 생깁니다.

```powershell
git clone https://github.com/dltldn1234/Snow-World.git
cd Snow-World\windows
cargo run --release
```

## 🧣 두 버전의 차이

| | macOS | Windows |
|---|:---:|:---:|
| 눈, 눈덩이, 눈사람과 대화 | ✅ | ✅ |
| 산타와 선물 | ✅ | ✅ |
| 내 캐릭터, 사이드 패널 | ✅ | ✅ |
| 캐릭터의 단색 배경 지우기 | ✅ | ✅ |
| 사진에서 인물이나 사물만 오려내기 | ✅ (macOS 14 이상) | ✅ |
| 바탕화면 위젯에 눈 쌓기 | ✅ | ❌ |
| 겨울 배경화면 | ✅ | ✅ |
| 미리보기 창 | ✅ | ❌ |

## 🔒 개인정보

서버도, 계정도, 사용 기록 수집도 없습니다. 화면을 촬영하지 않고 창과 아이콘의 위치만 읽습니다. 대사는 앱에 들어 있거나 직접 쓴 문장이고, 추가한 이미지와 대사는 내 컴퓨터에만 저장됩니다.

## 🛠️ 함께 만들기

버그와 아이디어는 [이슈](https://github.com/dltldn1234/Snow-World/issues)로 알려 주세요. 코드를 고칠 때는 `dev`에서 브랜치를 만들고 `dev`로 풀 리퀘스트를 보내 주세요.

```text
Sources/            macOS 앱 (SwiftUI, Core Animation)
├─ Simulation/      화면과 무관한 눈, 눈덩이, 눈사람의 움직임
├─ Rendering/       그리기
└─ ScreenTopology/  창, Dock, 아이콘 위치 찾기
Tests/              macOS 시뮬레이션 테스트
windows/            Windows 앱 (Rust, Direct2D)
├─ src/sim/         macOS의 Simulation을 옮긴 코드
└─ src/app/         창 찾기, 그리기, 패널, 설정 창
```

| | 테스트 |
|---|---|
| macOS | `xcodebuild test -workspace SnowWorld.xcworkspace -scheme SnowSimulationTests` |
| Windows | `cd windows` 후 `cargo test` (움직임 테스트는 macOS에서도 실행됩니다) |

Windows 버전은 사진을 오려낼 때 Xuebin Qin 등이 만든 [U²-Net](https://github.com/xuebinqin/U-2-Net)의 작은 모델을 씁니다. 모델의 라이선스는 [Apache-2.0](windows/assets/u2netp-LICENSE.txt)입니다.

앞으로의 계획은 [`docs/IMPLEMENTATION_PLAN.md`](docs/IMPLEMENTATION_PLAN.md)에 있습니다.

<p align="center">☃️ 따뜻한 겨울 보내세요 ☃️</p>
