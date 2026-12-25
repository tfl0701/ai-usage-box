# AI 사용량 박스

> **AI Usage Box** is a small macOS desktop widget that shows how much of your weekly (and 5-hour) limit you have used in Gemini, Claude, Codex and Grok. It asks the command-line tools already installed and signed in on your Mac. The interface is in Korean. Unofficial; not affiliated with any of these companies.

제미나이·클로드·코덱스·그록의 **이번 주 쓴 양**을 바탕화면의 작은 박스 하나로 보여 주는 맥 앱이다.
마우스를 올리면 한도별 사용량과 초기화 시각이 나온다.

이 앱에는 로그인 기능이 없다. 이 맥에 이미 설치하고 로그인해 둔 각 회사의 명령줄 도구에
사용량을 물어보고, 그 답을 보여 준다.

만들면 나오는 파일 이름은 `사용량.app`이고, 메뉴와 화면은 한국어다.

## 필요한 것

- macOS 14 이상
- Swift 6.0 이상. Xcode나 Xcode Command Line Tools에 들어 있다. `swift --version`으로 확인한다
- 보고 싶은 AI의 명령줄 도구와 로그인. **쓰는 것만 있으면 된다**

| AI | 필요한 명령 | 로그인 |
|---|---|---|
| 제미나이, 안티그래비티 | `agy` | `agy login` |
| 클로드 | `claude` (Claude Code) | `claude auth login` |
| 코덱스 | `codex`. ChatGPT 맥 앱에 든 것도 찾는다 | `codex login` |
| 그록 | `grok` | `grok login` |

도구의 설치 방법은 각 회사의 안내를 따른다. 도구가 바뀌면 이 앱이 답을 읽지 못할 수 있다.
준비됐는지는 터미널에서 먼저 확인할 수 있다.

```sh
agy usage --json
grok usage --json
codex login status
claude auth status
```

ChatGPT 앱에 든 `codex`만 있으면 `codex` 자리에 아래 폴더 목록의 전체 경로를 쓴다.
`codex`와 `claude`의 두 줄은 사용량이 아니라 로그인 상태를 보여 준다.

### 명령을 찾는 폴더

네 도구 모두 아래 폴더를 차례로 찾는다. 다른 곳에 설치했다면 이 중 한 곳에 링크를 만든다.

1. 그 도구만의 자리
   - 코덱스: `/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex`
   - 그록: `~/.grok/bin/grok`
2. `~/.local/bin`
3. `/opt/homebrew/bin`
4. `/usr/local/bin`

## 만들기

이 저장소를 내려받은 폴더에서 돌린다. 외부 패키지는 받지 않는다.

```sh
./build.sh
```

`dist/사용량.app`(앱)과 `dist/사용량`(명령)이 생긴다. 다른 폴더에 만들려면 `--out`을 붙인다.
상대 경로는 명령을 부른 폴더를 기준으로 한다.

```sh
./build.sh --out ~/Desktop/사용량박스
```

- 같은 자리에 이 앱이 있으면 새것을 다 만든 뒤 바꾼다
- 그 자리의 `사용량.app`이 다른 앱이거나 링크이면 지우지 않고 멈춘다
- 그 자리의 `사용량`이 이 스크립트가 만든 명령이 아니어도 멈춘다
- 앱은 이 맥에서 ad-hoc으로 서명한다. 애플 개발자 서명이나 공증은 없다

## 켜기

```sh
open dist/사용량.app
```

Finder에서 두 번 눌러도 된다. Dock에는 나오지 않는다. 계속 쓸 것이면 `사용량.app`을
`/Applications`로 옮긴 뒤 켠다. 앱만 옮기면 `dist/사용량` 명령은 옆에 있던 앱을 찾지 못해
동작하지 않는다. 그때 쓰는 방법은 [명령줄](#명령줄)에 있다.

## 쓰기

- **옮기기**: 박스를 끌어 놓는다. 자리는 기억한다
- **자세히 보기**: 박스에 마우스를 잠깐 올려 둔다
- **메뉴**: 박스를 오른쪽 클릭하거나 Control을 누른 채 클릭한다

켜 둔 AI는 5분마다, 그리고 맥이 잠자기에서 깨어날 때 다시 조회한다. 바로 보려면 메뉴의
**지금 새로고침**을 누른다. 시각은 이 맥의 시간대로 보인다.

### 숫자와 기호

- 기본은 주간에 **쓴 양**이다. 5시간 값이 80% 이상이고 주간보다 크면 5시간 값을 보이고 밑줄을 긋는다
- 80%부터 노란색, 95%부터 빨간색 계열로 바뀐다
- 자물쇠는 로그인 필요, 가위표는 조회 실패, 시계는 오래된 값(마지막 성공 후 15분 이상), 점 세 개는 첫 조회 중이다
- 조회가 실패해도 0%로 바꾸지 않는다. 마우스를 올리면 마지막으로 읽은 값과 시각이 나온다

### 박스에 보일 AI 고르기

메뉴의 **박스에 표시** 아래에서 AI를 눌러 켜고 끈다. **한 번에 최대 4개**를 켤 수 있다.
처음에는 제미나이·클로드·코덱스·그록이 켜져 있고 안티그래비티는 꺼져 있다.
쓰지 않는 AI는 꺼 두면 그 명령을 돌리지 않는다.

마크는 맥에 설치된 Gemini·Claude·ChatGPT·Grok 앱의 아이콘을 읽어서 쓴다.
`/Applications`와 `~/Applications`에서 찾고, 없으면 글자로 보인다.

### 배경 맞추기

메뉴의 **배경 조절…**에서 투명도(0~95%)와 밝기(0~100%)를 바꾼다.
시스템 설정의 «투명도 줄이기»가 켜져 있으면 박스는 불투명하게 보인다.

## 다른 AI 추가하기

사용량을 JSON으로 알려 주는 명령이 있으면 메뉴의 **＋ 다른 AI 추가…**로 넣을 수 있다.
예를 들어 `narae usage --json`이라는 명령이 이렇게 답한다고 하자.

```json
{
  "week":  { "left": 68, "reset": "2026-03-17T02:00:00Z" },
  "short": { "left": 88, "reset": "2026-03-14T14:30:00Z" }
}
```

| 칸 | 넣을 것 |
|---|---|
| 이름 | `나래` |
| 조회 명령 | `narae usage --json` |
| 주간 비율 자리 / 초기화 시각 자리 | `week.left` / `week.reset` |
| 5시간 비율 자리 / 초기화 시각 자리 (선택) | `short.left` / `short.reset` |
| 비율의 뜻 | 남은 양 |

시험이 성공해야 추가할 수 있다. 이미 4개가 켜져 있으면 꺼진 채로 목록에 들어간다.

- 명령은 이름만 쓰거나 `/` 또는 `~/`로 시작하는 전체 경로로 쓴다. `./x`, `a/b` 같은 상대 경로는 받지 않는다.
  이름만 쓰면 `~/.local/bin`, `/opt/homebrew/bin`, `/usr/local/bin`과 시스템 폴더에서 찾는다
- 셸을 거치지 않으므로 `|`, `>`, `&&`, `$(...)`는 동작하지 않는다. 인수 속의 `~/`도 풀리지 않는다
- 명령은 종료 코드 0으로 끝나고, 표준 출력에 JSON만 내야 한다
- 자리는 점으로 잇고 배열은 0부터 센다. 예: `limits.0.left`
- 비율은 0~100 사이의 숫자여야 한다. `"68"` 같은 문자열은 받지 않는다
- 초기화 시각은 시간대가 붙은 ISO 8601이어야 한다. 예: `2026-03-17T11:00:00+09:00`

> **주의.** 추가한 명령은 이 맥의 앱 설정에 그대로 저장되고, 켜 둔 동안 5분마다 **내 계정의 권한으로**
> 실행된다. 직접 확인해서 믿을 수 있는 명령만 넣는다. 명령에 비밀번호·토큰·API 키를 적지 않는다.

지우려면 메뉴의 **추가한 AI 지우기**에서 고른다.

## 명령줄

```sh
dist/사용량 --print                          # 켜 둔 AI를 한 번 조회해 글로 출력
dist/사용량 --snapshot 그림.png --live       # 켜 둔 AI를 한 번 조회해 실제 사용량을 그림으로 저장
dist/사용량 --snapshot 그림.png --scene no-icon # 지어낸 값으로 표본 장면을 저장
dist/사용량 --help                           # 나머지 명령과 장면 이름
```

`dist/사용량`은 같은 폴더의 `사용량.app`을 부른다. 앱을 `/Applications`로 옮겼으면 앱 안의 실행 파일을 바로 쓴다.

```sh
/Applications/사용량.app/Contents/MacOS/UsageBox --print
```

`--snapshot`에는 `--scene <이름>`과 `--live` 중 하나를 꼭 붙인다. 둘 다 없거나 둘 다 있으면 안내만 하고 끝난다.
`--print`와 `--live`는 앱에서 켜 둔 AI만 조회한다. 저장한 설정이 없으면 처음 켜지는 넷을 조회한다.
`--print`는 하나라도 읽지 못하면 종료 코드 1을 낸다. 모두 꺼져 있으면 안내만 내고 0으로 끝난다.
그림을 저장할 때 같은 이름의 파일이 있으면 덮어쓴다.

> **공유하기 전에.** `--print`의 출력, `--live`로 만든 그림, 박스를 찍은 화면에는 내 실제 사용량과
> 초기화 시각이 들어 있다. 공개할 그림은 `--scene no-icon`으로 만든다. 값은 지어낸 것이고 마크도 글자로
> 나온다. 다른 장면에는 이 맥에 설치된 앱의 아이콘이 들어갈 수 있다.

## 무엇을 돌리고 무엇을 저장하나

앱이 조회할 때 돌리는 명령은 아래와 직접 추가한 명령뿐이다.

| AI | 명령 |
|---|---|
| 제미나이, 안티그래비티 | `agy usage --json` (둘 다 켜도 한 번만 돌린다) |
| 클로드 | `claude --safe-mode --no-session-persistence --strict-mcp-config --tools "" -p /usage --output-format json` |
| 코덱스 | `codex app-server`에 `account/rateLimits/read` 요청 |
| 그록 | `grok usage --json` |

이 앱의 코드는 로그인 파일이나 키체인을 읽지 않고, 스스로 인터넷에 연결하지도 않는다.
각 도구는 자기 로그인으로 자기 서버에 연결할 수 있고, 그 도구가 남기는 기록은 도구마다 다르다.
명령이 낸 원문 출력은 저장하지 않는다.

저장하는 것은 이 맥 안의 아래 자료가 전부다.

**`~/Library/Application Support/io.github.tfl0701.usagebox/`**

- `state.json`: AI별 마지막 사용률, 초기화 시각, 마지막 성공 시각, 마지막 실패의 종류
- `probe/`: 조회 명령을 돌리는 폴더. 앱은 여기에 파일을 만들지 않는다

**앱 설정(`io.github.tfl0701.usagebox`)**

- 켜 둔 AI 목록
- 직접 추가한 AI의 이름, 글자, 고른 앱의 경로, 조회 명령과 인수, 결과 자리, 비율의 뜻
- 박스 자리, 항상 위, 배경의 투명도와 밝기
- macOS가 스스로 적는 값. 예를 들어 앱 선택 창에서 마지막으로 연 폴더가 남을 수 있다

**로그인할 때 자동 실행**을 켜면 macOS의 로그인 항목에도 등록된다.

## 지우기

순서대로 한다. 앱을 먼저 지우면 자동 실행 등록이 남을 수 있다.

1. 메뉴에서 **로그인할 때 자동 실행**의 체크를 끈다
2. 메뉴에서 **종료**를 누른다
3. `사용량.app`과 `사용량` 명령을 휴지통에 버린다
4. 저장한 자료까지 지우려면 아래를 돌린다. 되돌릴 수 없다

```sh
rm -r "$HOME/Library/Application Support/io.github.tfl0701.usagebox"
defaults delete io.github.tfl0701.usagebox
```

## 고치기

```sh
swift build --build-tests
swift test --skip-build
```

`Sources/UsageBoxCore`에 조회·해석·상태가, `Sources/UsageBoxApp`에 창과 화면이 있다.
쓰고 있는 앱과 섞이지 않게 시험하려면 아이디와 폴더를 다르게 준다. 자료와 설정도 따로 쓴다.

```sh
./build.sh --out ~/Desktop/사용량시험 --bundle-id io.github.tfl0701.usagebox.test
```

## 알아 둘 것

개인이 만든 비공식 도구다. Google, Anthropic, OpenAI, xAI와 관계가 없고 이들의 승인이나 지원을 받지 않는다.
제품 이름과 아이콘, 상표는 각 회사의 것이다. 이 저장소에는 각 회사의 아이콘 파일이 들어 있지 않다.

[MIT 사용 허가](LICENSE)를 따른다.
