#!/bin/bash
# CaptureDocuments.app を組み立てるスクリプト
#   ./scripts/build-app.sh           → build/CaptureDocuments.app を作る
#   ./scripts/build-app.sh install   → さらに ~/Applications にコピーする
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="CaptureDocuments"
APP="build/${APP_NAME}.app"
INSTALLED_APP="$HOME/Applications/${APP_NAME}.app"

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
cp -X LICENSE "$STAGED_APP/Contents/Resources/LICENSE"

ICONSET="$STAGING/AppIcon.iconset"
mkdir "$ICONSET"
for size in 16 32 128 256 512; do
  double=$((size * 2))
  sips -z "$size" "$size" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z "$double" "$double" Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$STAGED_APP/Contents/Resources/AppIcon.icns" "$ICONSET"

# インストール済みの署名要件を取得する。簡易署名の要件はコードの版ごとに変わる。
INSTALLED_REQUIREMENT=""
if [ -d "$INSTALLED_APP" ]; then
  SIGNATURE="$(codesign --display --verbose=2 -r - "$INSTALLED_APP" 2>&1 || true)"
  if [[ "$SIGNATURE" != *"Signature=adhoc"* ]]; then
    INSTALLED_REQUIREMENT="$(printf '%s\n' "$SIGNATURE" | sed -n 's/^designated => //p')"
  fi
fi

IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
  IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  # 以前の証明書がまだ使えるときは、有効な候補の並び順にかかわらず同じ証明書を使う。
  if [ -n "$INSTALLED_REQUIREMENT" ] &&
     codesign --display "--extract-certificates=$STAGING/installed-cert" "$INSTALLED_APP" >/dev/null 2>&1 &&
     [ -s "$STAGING/installed-cert0" ]; then
    INSTALLED_CERT="$(shasum -a 1 "$STAGING/installed-cert0" | awk '{print toupper($1)}')"
    IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk -v cert="$INSTALLED_CERT" 'toupper($2) == cert {print $2; exit}')"
  fi
  if [ -z "$IDENTITY" ]; then
    IDENTITY="$(printf '%s\n' "$IDENTITIES" | awk '/"(Apple Development|Developer ID Application):/ {print $2; exit}')"
  fi
fi

if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ]; then
  echo "▶ 証明書で署名します"
  codesign --force --sign "$IDENTITY" "$STAGED_APP"
else
  echo "▶ 簡易署名でビルドします。更新時はmacOSから再許可を求められます"
  codesign --force --sign - "$STAGED_APP"
fi
codesign --verify --strict "$STAGED_APP"

if [ -n "$INSTALLED_REQUIREMENT" ] &&
   ! codesign --verify -R "=$INSTALLED_REQUIREMENT" "$STAGED_APP" >/dev/null 2>&1; then
  if [ "${1:-}" = "install" ] && [ "${CODESIGN_ALLOW_IDENTITY_CHANGE:-0}" != "1" ]; then
    echo "インストール済みアプリの署名要件を満たさないため、更新を中止しました。" >&2
    echo "現在の署名と互換性のある証明書を選び、もう一度実行してください。" >&2
    exit 1
  fi
  echo "▶ このビルドへの切り替え後は、macOSで撮影の許可を設定してください"
fi

if [ "${1:-}" = "install" ]; then
  mkdir -p "${INSTALLED_APP%/*}"
  rm -rf "$INSTALLED_APP"
  cp -R "$STAGED_APP" "${INSTALLED_APP%/*}/"
  echo "✅ ~/Applications/${APP_NAME}.app にインストールしました"
fi

# Finder や同期サービスによる属性の付与を避け、署名は一時フォルダで済ませる。
mkdir -p build
rm -rf "$APP"
mv "$STAGED_APP" "$APP"
echo "✅ できました: $APP"
