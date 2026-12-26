#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# 知识库同步偶发产生「 2」幽灵重复源文件（同名类型重复定义会毁掉构建），打包前清理
find GTGo -name "* 2.swift" -delete 2>/dev/null || true
rm -f "appcast 2.json" 2>/dev/null || true

PROJECT="GTGo.xcodeproj"
SCHEME="GTGo"
CONFIG="Release"

SETTINGS="$(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" -showBuildSettings 2>/dev/null)"
VERSION="$(echo "$SETTINGS" | awk '/^[[:space:]]*MARKETING_VERSION = /{print $3; exit}')"
BUILD="$(echo "$SETTINGS" | awk '/^[[:space:]]*CURRENT_PROJECT_VERSION = /{print $3; exit}')"
if [ -z "$VERSION" ] || [ -z "$BUILD" ]; then
  echo "无法读取版本号" >&2
  exit 1
fi

# 命名规则：GTGo-标记-版本号-构建号.ipa（标记 beta / release）
case "$VERSION" in
  *-beta.*) MARKER="beta"; BASE="${VERSION%-beta.*}" ;;
  *) MARKER="release"; BASE="$VERSION" ;;
esac

OUT="build/GTGo-${MARKER}-${BASE}-${BUILD}.ipa"
DERIVED="build/DerivedData"

rm -rf "$DERIVED"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" \
  -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  ENABLE_CODE_COVERAGE=NO DEPLOYMENT_POSTPROCESSING=YES build >/dev/null

APP="$DERIVED/Build/Products/${CONFIG}-iphoneos/GTGo.app"
if [ ! -d "$APP" ]; then
  echo "构建失败：未找到产物" >&2
  exit 1
fi

STAGE="$(mktemp -d)"
mkdir -p "$STAGE/Payload"
cp -R "$APP" "$STAGE/Payload/"
STAGE_APP="$STAGE/Payload/GTGo.app"
# 新版 macOS 会给 DerivedData 里的可执行文件附着 com.apple.provenance 等
# 来源追踪属性，codesign 直接拒绝；在暂存副本上清属性并签名可正常通过。
xattr -cr "$STAGE_APP"
# DEBUG 演示容器及其被同步组平铺到 App 根目录的副本不进入 Release 包。
rm -rf "$STAGE_APP/DemoContainer"
if [ -d "$ROOT/GTGo/DemoContainer" ]; then
  while IFS= read -r -d '' demoFile; do
    base="$(basename "$demoFile")"
    rm -f "$STAGE_APP/$base"
  done < <(find "$ROOT/GTGo/DemoContainer" -type f -print0)
fi
# Release 关闭代码覆盖率并裁掉本地/调试符号，避免未使用符号撑大 __LINKEDIT。
xcrun strip -S -x "$STAGE_APP/GTGo" 2>/dev/null
# Embed entitlements (App Groups) via ad-hoc signature so sideload signers
# preserve/register them; without this the sandbox escape has no group.
if [ -d "$STAGE_APP/PlugIns/GTGoShare.appex" ]; then
  xattr -cr "$STAGE_APP/PlugIns/GTGoShare.appex"
  codesign -f -s - --entitlements "$ROOT/Config/GTGoShare.entitlements" "$STAGE_APP/PlugIns/GTGoShare.appex"
fi
if [ -d "$STAGE_APP/PlugIns/GTLiveProcess.appex" ]; then
  xattr -cr "$STAGE_APP/PlugIns/GTLiveProcess.appex"
  codesign -f -s - --entitlements "$ROOT/Config/GTGo.entitlements" "$STAGE_APP/PlugIns/GTLiveProcess.appex"
fi
if [ -f "$STAGE_APP/Frameworks/TweakLoader.dylib" ]; then
  xattr -cr "$STAGE_APP/Frameworks/TweakLoader.dylib"
  codesign -f -s - "$STAGE_APP/Frameworks/TweakLoader.dylib"
fi
codesign -f -s - --entitlements "$ROOT/Config/GTGo.entitlements" "$STAGE_APP/GTGo"

mkdir -p build
rm -f "$OUT"
(
  cd "$STAGE"
  COPYFILE_DISABLE=1 /usr/bin/zip -q -9 -r -y -X "$ROOT/$OUT" Payload
)
rm -rf "$STAGE"

unzip -t "$OUT" >/dev/null
echo "$OUT"
shasum -a 256 "$OUT"
