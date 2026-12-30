#!/bin/bash
# <폴더>/사용량.app 과 명령 <폴더>/사용량 을 만든다. 기본 폴더는 dist.
# 외부 패키지를 받지 않고 ad-hoc으로 서명한다.
set -euo pipefail

# 상대 경로로 준 --out은 부른 폴더를 기준으로 한다. 그래서 옮겨 가기 전에 적어 둔다.
CALLER="$PWD"
cd "$(dirname "$0")"

APP_NAME="사용량"
EXEC_NAME="UsageBox"   # 안쪽 실행파일 이름만 영문이다(아래 «서명» 주석).
BUNDLE_ID="io.github.tfl0701.usagebox"
VERSION="1.0.1"
DIST="$PWD/dist"

usage() { echo "쓰기: $0 [--out <폴더>] [--bundle-id <아이디>]"; }
die() { echo "$1" >&2; exit 1; }

# 값이 빠졌거나 비었으면 멈춘다. 빈 폴더 이름이 «/사용량.app»이 되는 일을 막는다.
need_value() {
  if [ "$2" -lt 2 ] || [ -z "$3" ]; then die "$1 뒤에 값이 필요합니다."; fi
  case "$3" in --*) die "$1 뒤에 값이 필요합니다." ;; esac
}

# 시험할 사본은 다른 폴더와 다른 아이디로 만든다. 아이디가 다르면 설정과 자료도 따로 쓴다.
#   ./build.sh --out ~/어딘가 --bundle-id io.github.tfl0701.usagebox.test
while [ $# -gt 0 ]; do
  case "$1" in
    --out)       need_value "$1" $# "${2-}"; DIST="$2"; shift 2 ;;
    --bundle-id) need_value "$1" $# "${2-}"; BUNDLE_ID="$2"; shift 2 ;;
    -h|--help)   usage; exit 0 ;;
    *)           echo "모르는 인자: $1" >&2; usage >&2; exit 1 ;;
  esac
done

case "$BUNDLE_ID" in *[!A-Za-z0-9.-]*) die "아이디에는 영문·숫자·점·붙임표만 쓸 수 있습니다: $BUNDLE_ID" ;; esac
# 아이디는 자료 폴더의 이름이 된다. «.»나 «..»처럼 다른 폴더를 가리킬 수 있는 것은 받지 않는다.
case "$BUNDLE_ID" in .*|*.|*..*) die "아이디의 앞뒤에 점을 두거나 점을 이어 쓸 수 없습니다: $BUNDLE_ID" ;; esac
# 앞이 «-»인 폴더 이름이 명령의 옵션으로 읽히지 않게 한다.
case "$DIST" in /*) ;; *) DIST="$CALLER/$DIST" ;; esac

APP="$DIST/$APP_NAME.app"
COMMAND="$DIST/$APP_NAME"

# 터미널에서 «사용량 --print» 처럼 쓰는 실행기의 내용.
launcher() {
  cat <<WRAPPER
#!/bin/bash
exec "\$(cd "\$(dirname "\$0")" && pwd)/$APP_NAME.app/Contents/MacOS/$EXEC_NAME" "\$@"
WRAPPER
}

# 바꿔도 되는 자리인지 본다. 이 스크립트가 만든 것이 아니면 지우지 않고 멈춘다.
check_target() {
  local path old
  for path in "$APP" "$COMMAND"; do
    if [ -L "$path" ]; then die "링크라서 바꾸지 않습니다: $path"; fi
  done
  if [ -e "$APP" ]; then
    old="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null)" || old=""
    if [ "$old" != "$BUNDLE_ID" ]; then
      die "다른 앱이 있어 멈춥니다: $APP (아이디: ${old:-읽을 수 없음})"
    fi
  fi
  # 내용 전체가 같은 일반 파일일 때만 이 스크립트가 만든 실행기로 본다.
  if [ -e "$COMMAND" ]; then
    if [ ! -f "$COMMAND" ] || ! launcher | cmp -s - "$COMMAND"; then
      die "이 스크립트가 만든 것이 아니어서 멈춥니다: $COMMAND"
    fi
  fi
}
check_target

echo "[1/5] 빌드"
swift build -c release --product UsageBoxApp

BINARY=".build/release/UsageBoxApp"
[ -x "$BINARY" ] || die "빌드 결과가 없습니다: $BINARY"

echo "[2/5] 앱 묶음 만들기"
# 같은 폴더 안의 임시 자리에서 다 만든 뒤 한 번에 옮긴다. 중간에 실패해도 있던 앱이 남는다.
mkdir -p "$DIST"
WORK="$(mktemp -d "$DIST/.usagebox-build.XXXXXX")"
NEW="$WORK/$APP_NAME.app"
SWAPPING=0

# 있던 앱과 명령을 둘 다 제자리로 돌려놓는다. 새것이 이미 옮겨졌는지는 임시 자리를 보고 안다.
restore() {
  if [ ! -e "$NEW" ] && [ -e "$APP" ]; then mv "$APP" "$NEW" || return 1; fi
  if [ -e "$WORK/old.app" ]; then mv "$WORK/old.app" "$APP" || return 1; fi
  if [ ! -e "$WORK/command" ] && [ -e "$COMMAND" ]; then mv "$COMMAND" "$WORK/command" || return 1; fi
  if [ -e "$WORK/old.command" ]; then mv "$WORK/old.command" "$COMMAND" || return 1; fi
}
cleanup() {
  if [ "$SWAPPING" = 1 ]; then
    if restore; then
      echo "바꾸지 못해 있던 것을 되돌렸습니다." >&2
    else
      echo "되돌리지 못했습니다. 있던 것은 여기에 남아 있습니다: $WORK" >&2
      return
    fi
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$NEW/Contents/MacOS" "$NEW/Contents/Resources"
cp "$BINARY" "$NEW/Contents/MacOS/$EXEC_NAME"

cat > "$NEW/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
</dict>
</plist>
PLIST

printf 'APPL????' > "$NEW/Contents/PkgInfo"

echo "[3/5] 서명"
# 주 실행파일 이름이 한글이면 codesign --verify 가 «a sealed resource is missing or
# invalid»로 거부한다(영문 이름은 통과). 그래서 안쪽 이름만 영문으로 둔다.
# 안에 든 다른 묶음이 없어 --deep 은 필요 없다.
codesign --force --sign - --timestamp=none "$NEW"
codesign --verify --verbose=1 "$NEW"

echo "[4/5] 명령 만들기"
launcher > "$WORK/command"
chmod +x "$WORK/command"

echo "[5/5] 제자리로 옮기기"
check_target   # 빌드하는 사이 바뀌었을 수 있어 옮기기 직전에 다시 본다.
# 둘 다 바뀐 뒤에만 있던 것을 버린다. 그 전에 멈추면 cleanup이 둘 다 되돌린다.
SWAPPING=1
if [ -e "$APP" ]; then mv "$APP" "$WORK/old.app"; fi
if [ -e "$COMMAND" ]; then mv "$COMMAND" "$WORK/old.command"; fi
mv "$NEW" "$APP"
mv "$WORK/command" "$COMMAND"
SWAPPING=0

echo "앱:   $APP"
echo "명령: $COMMAND --print"
