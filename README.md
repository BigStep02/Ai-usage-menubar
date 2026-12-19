<div align="center">

<img src="docs/icon.png" width="112" alt="AI 사용량 앱 아이콘">

# AI 사용량 메뉴바

**클로드, 코덱스, 제미나이 사용량을 맥 메뉴바에서 바로 확인하세요.**

<sub>A macOS menu bar app that shows your Claude, Codex, and Gemini usage at a glance.</sub>

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-3A302A?logo=apple&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-3A302A)
![SwiftUI](https://img.shields.io/badge/SwiftUI-D9704C?logo=swift&logoColor=white)

<img src="docs/menu.png" width="206" alt="메뉴바에 표시된 클로드 23%, 코덱스 7%">

<br><br>

<img src="docs/light.png" width="320" alt="라이트 모드 화면">
&nbsp;&nbsp;
<img src="docs/dark.png" width="320" alt="다크 모드 화면">

<sub>화면의 숫자는 예시입니다.</sub>

</div>

## 주요 기능

| | 기능 | 설명 |
|:-:|---|---|
| 📊 | **한도 확인** | 클로드의 5시간·주간 한도와 코덱스 한도를 막대로 표시 |
| ⏱️ | **초기화 시각** | 한도가 언제 초기화되는지 표시 |
| 🔔 | **알림** | 사용률이 80%, 95%에 도달하면 알림 |
| 🌗 | **라이트·다크 모드** | 맥 설정에 맞춰 자동 전환 |

## 시작하기

**필요한 것:** 애플 실리콘 맥, macOS 14 이상, Python 3, Xcode 명령줄 도구(`xcode-select --install`)

```bash
git clone https://github.com/BigStep02/Ai-usage-menubar.git
cd Ai-usage-menubar
zsh 메뉴바/만들기.sh
open "메뉴바/AI 사용량.app"
```

> [!NOTE]
> 앱은 저장소 폴더 안에서 실행하세요. 앱만 다른 곳으로 옮기면 사용 기록을 찾지 못합니다.
> 처음 실행하면 맥 시작 시 자동 실행이 켜지며, 앱의 설정 메뉴에서 끌 수 있습니다.

## 사용량 연결하기

| AI | 표시 내용 | 준비할 것 |
|---|---|---|
| 🟠 **클로드** | 5시간·주간 사용률 | 공식 사용률을 직접 기록 |
| 🟢 **코덱스** | 한도, 오늘 토큰 | `/Applications`의 ChatGPT 앱, 토큰은 호출 기록 |
| 🔵 **제미나이** | 오늘·최근 7일 토큰 | 호출 기록 |

### 클로드

[공식 사용량 화면](https://claude.ai/settings/usage)의 값을 기록합니다.

```bash
# 5시간 사용률, 초기화 시각, 주간 사용률, 초기화 시각
python3 사용량기록.py 17 2026-12-19T20:10:00Z 6 2026-12-24T15:00:00Z
```

그 뒤에 늘어난 사용량은 `~/.claude/projects` 기록으로 계산하고 **"약"** 을 붙여 표시합니다. 기록한 값이 없으면 추정하지 않고 "–"로 표시합니다.

<details>
<summary><b>코덱스·제미나이 호출 기록 형식</b></summary>

<br>

호출할 때마다 `사용량/직원.jsonl`에 한 줄씩 추가합니다. 이 파일을 만드는 프로그램은 저장소에 없습니다.

```json
{"t": 1797696549, "worker": "codex", "model": "모델 이름", "fresh": 2299, "cached": 9088}
```

| 항목 | 뜻 |
|---|---|
| `t` | 유닉스 시각(초) |
| `worker` | `codex` 또는 `gemini` |
| `fresh` | 새로 쓴 토큰 수 |
| `cached` | 캐시에서 읽은 토큰 수 |

</details>

## 개인정보

- 클로드 로그인 정보를 읽지 않습니다.
- 코덱스 한도는 ChatGPT 앱에 포함된 코덱스가 조회하며, 로그인도 코덱스가 처리합니다.
- 사용 기록이 저장되는 `사용량/` 폴더는 깃에 올라가지 않습니다.

## 개발

```bash
python3 메뉴바/계산시험.py   # 빌드한 뒤 가짜 기록으로 계산 시험
```

| 파일 | 역할 |
|---|---|
| `메뉴바/main.swift` | 메뉴바와 화면 |
| `메뉴바/Usage.swift` | 사용량 계산 |
| `메뉴바/아이콘.swift` | 앱 아이콘 그리기 |
| `사용량기록.py` | 클로드 공식 사용률 기록 |
