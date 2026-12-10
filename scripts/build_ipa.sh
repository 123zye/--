#!/usr/bin/env bash
#
# 在 macOS 上把 GhostRoute 编译成 .ipa。
#
# 用法：
#   TEAM_ID=ABCDE12345 ./scripts/build_ipa.sh              # 正常签名，导出 development 版 ipa
#   TEAM_ID=ABCDE12345 METHOD=ad-hoc ./scripts/build_ipa.sh
#   ./scripts/build_ipa.sh --unsigned                      # 不签名，只打包 Payload（越狱/TrollStore 用）
#
# 环境变量：
#   TEAM_ID        Apple 开发者 Team ID（签名模式必填）
#   METHOD         development | ad-hoc | app-store | enterprise，默认 development
#   CONFIGURATION  Release | Debug，默认 Release
#
set -euo pipefail

cd "$(dirname "$0")/.."

SCHEME="GhostRoute"
CONFIGURATION="${CONFIGURATION:-Release}"
METHOD="${METHOD:-development}"
UNSIGNED=0

for arg in "$@"; do
  case "$arg" in
    --unsigned) UNSIGNED=1 ;;
    *) echo "未知参数：$arg" && exit 1 ;;
  esac
done

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "❌ 找不到 xcodebuild。这个脚本必须在装了 Xcode 的 macOS 上运行。"
  exit 1
fi

if [ ! -d "GhostRoute.xcodeproj" ]; then
  if command -v xcodegen >/dev/null 2>&1; then
    echo "▸ 生成 Xcode 工程…"
    xcodegen generate
  else
    echo "❌ 没有 GhostRoute.xcodeproj，也没有 xcodegen。"
    echo "   brew install xcodegen && xcodegen generate"
    exit 1
  fi
fi

BUILD_DIR="$PWD/build"
ARCHIVE="$BUILD_DIR/GhostRoute.xcarchive"
EXPORT_DIR="$BUILD_DIR/ipa"

rm -rf "$ARCHIVE" "$EXPORT_DIR"
mkdir -p "$EXPORT_DIR"

COMMON_ARGS=(
  -project GhostRoute.xcodeproj
  -scheme "$SCHEME"
  -configuration "$CONFIGURATION"
  -destination "generic/platform=iOS"
  -archivePath "$ARCHIVE"
  -allowProvisioningUpdates
)

if [ "$UNSIGNED" -eq 1 ]; then
  echo "▸ 归档（不签名）…"
  xcodebuild "${COMMON_ARGS[@]}" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    clean archive

  APP_PATH="$ARCHIVE/Products/Applications/GhostRoute.app"
  if [ ! -d "$APP_PATH" ]; then
    echo "❌ 归档里没有 GhostRoute.app：$APP_PATH"
    exit 1
  fi

  rm -rf "$BUILD_DIR/Payload"
  mkdir -p "$BUILD_DIR/Payload"
  cp -R "$APP_PATH" "$BUILD_DIR/Payload/"
  ( cd "$BUILD_DIR" && zip -qry "$EXPORT_DIR/GhostRoute-unsigned.ipa" Payload )

  echo "✅ 未签名 ipa：$EXPORT_DIR/GhostRoute-unsigned.ipa"
  echo "   这个包不能直接装到未越狱设备；TrollStore / 越狱环境可用，或自行重签。"
  exit 0
fi

if [ -z "${TEAM_ID:-}" ]; then
  echo "❌ 签名模式需要 TEAM_ID。"
  echo "   TEAM_ID=ABCDE12345 ./scripts/build_ipa.sh"
  echo "   或者打包未签名版本：./scripts/build_ipa.sh --unsigned"
  exit 1
fi

echo "▸ 归档…"
xcodebuild "${COMMON_ARGS[@]}" \
  DEVELOPMENT_TEAM="$TEAM_ID" \
  CODE_SIGN_STYLE=Automatic \
  clean archive

cat > "$BUILD_DIR/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>${METHOD}</string>
	<key>teamID</key>
	<string>${TEAM_ID}</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>stripSwiftSymbols</key>
	<true/>
	<key>compileBitcode</key>
	<false/>
	<key>destination</key>
	<string>export</string>
</dict>
</plist>
PLIST

echo "▸ 导出 ipa…"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT_DIR" \
  -exportOptionsPlist "$BUILD_DIR/ExportOptions.plist" \
  -allowProvisioningUpdates

echo
echo "✅ 完成："
ls -lh "$EXPORT_DIR"
