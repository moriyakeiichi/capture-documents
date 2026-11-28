#!/bin/bash
# CaptureDocuments.app を組み立てるスクリプト
#   ./scripts/build-app.sh           → build/CaptureDocuments.app を作る
#   ./scripts/build-app.sh install   → さらに ~/Applications にコピーする
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="CaptureDocuments"
APP="build/${APP_NAME}.app"

# Xcode があれば、xcode-select の設定に関係なく Xcode のツールと SDK を使う
if [ -z "${DEVELOPER_DIR:-}" ] && xcode-select -p 2>/dev/null | grep -q CommandLineTools; then
  for xc in /Applications/Xcode.app /Applications/Xcode-beta.app; do
    if [ -d "$xc/Contents/Developer" ]; then
      export DEVELOPER_DIR="$xc/Contents/Developer"
      echo "▶ Xcode を使います: $xc"
      break
    fi
  done
fi

echo "▶ ビルド中…"
if ! swift build -c release; then
  # Xcode がなく Command Line Tools だけの場合、最新の SDK では SwiftUI のマクロ
  # （@State など）を展開できずに失敗することがある。古い SDK で順に試す
  CLT_SDKS="/Library/Developer/CommandLineTools/SDKs"
  if [ -n "${SDKROOT:-}" ] || [ ! -d "$CLT_SDKS" ] || xcodebuild -version >/dev/null 2>&1; then
    exit 1
  fi
  BUILT=""
  for sdk in $(ls -d "$CLT_SDKS"/MacOSX[0-9]*.sdk 2>/dev/null | sort -V -r); do
    echo "▶ SDK を変えて再ビルド: $(basename "$sdk")"
    if SDKROOT="$sdk" swift build -c release; then
      export SDKROOT="$sdk"
      BUILT=1
      break
    fi
  done
  if [ -z "$BUILT" ]; then
    echo "❌ ビルドできませんでした。Xcode をインストールすると解決する場合があります"
    exit 1
  fi
fi
BIN_DIR="$(swift build -c release --show-bin-path)"

echo "▶ アプリにまとめています…"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/capture-documents.XXXXXX")"
trap 'rm -rf "$STAGING"' EXIT
STAGED_APP="$STAGING/${APP_NAME}.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"
cp -X "$BIN_DIR/$APP_NAME" "$STAGED_APP/Contents/MacOS/$APP_NAME"
cp -X Resources/Info.plist "$STAGED_APP/Contents/Info.plist"

ICONSET="$STAGING/AppIcon.iconset"
mkdir "$ICONSET"
for size in 16 32 128 256 512; do
  double=$((size * 2))
  sips -z "$size" "$size" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$double" "$double" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$STAGED_APP/Contents/Resources/AppIcon.icns" "$ICONSET"

# 署名。開発用の証明書があればそれを使う（再ビルドしても許可が消えにくい）
IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/ { print $2; exit }')"
fi

if [ -n "$IDENTITY" ]; then
  echo "▶ 署名: $IDENTITY"
  codesign --force --sign "$IDENTITY" "$STAGED_APP"
else
  echo "▶ 開発用の証明書が見つからないため、簡易署名にします"
  echo "  （この場合、作り直すたびに「画面収録」「アクセシビリティ」の許可をやり直す必要があります）"
  codesign --force --sign - "$STAGED_APP"
fi
codesign --verify --strict "$STAGED_APP"

if [ "${1:-}" = "install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/${APP_NAME}.app"
  cp -R "$STAGED_APP" "$HOME/Applications/"
  echo "✅ ~/Applications/${APP_NAME}.app にインストールしました"
fi

# Finder や同期サービスによる属性の付与を避け、署名は一時フォルダで済ませる。
mkdir -p build
rm -rf "$APP"
mv "$STAGED_APP" "$APP"
echo "✅ できました: $APP"
