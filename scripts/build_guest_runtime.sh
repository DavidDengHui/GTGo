#!/bin/bash
set -euo pipefail

ROOT="${SRCROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
PLATFORM="${PLATFORM_NAME:-iphoneos}"
SDK="${SDKROOT:-$(xcrun --sdk "$PLATFORM" --show-sdk-path)}"
OUT_FRAMEWORKS="${TARGET_BUILD_DIR}/${FRAMEWORKS_FOLDER_PATH}"
OUT_PLUGINS="${TARGET_BUILD_DIR}/${PLUGINS_FOLDER_PATH}"

if [ "$PLATFORM" = "iphonesimulator" ]; then
  MIN_FLAGS=(-target arm64-apple-ios15.0-simulator -mios-simulator-version-min=15.0)
else
  MIN_FLAGS=(-target arm64-apple-ios15.0 -miphoneos-version-min=15.0)
fi

mkdir -p "$OUT_FRAMEWORKS" "$OUT_PLUGINS"

INCLUDES=(
  -I "$ROOT/GuestRuntime/Core"
  -I "$ROOT/GuestRuntime/Core/LiveContainer"
  -I "$ROOT/GuestRuntime/Core/LiveContainer/LivePlugInSupport"
  -I "$ROOT/GuestRuntime/Core/LiveContainer/Tweaks"
  -I "$ROOT/GuestRuntime/Core/litehook/src"
)

# TweakLoader.dylib: injected into guest app executables by the runtime patch.
xcrun clang -dynamiclib \
  -arch arm64 "${MIN_FLAGS[@]}" \
  -fobjc-arc -fmodules \
  -isysroot "$SDK" \
  "${INCLUDES[@]}" \
  -framework Foundation -framework UIKit -framework LocalAuthentication \
  "$ROOT"/GuestRuntime/TweakLoader/*.m \
  -o "$OUT_FRAMEWORKS/TweakLoader.dylib" \
  -Wl,-undefined,dynamic_lookup
codesign --force --sign - "$OUT_FRAMEWORKS/TweakLoader.dylib" >/dev/null 2>&1 || true


# GTLiveProcess.appex: separate extension process for small-window guest apps.
APPEX="$OUT_PLUGINS/GTLiveProcess.appex"
rm -rf "$APPEX"
mkdir -p "$APPEX"
sed \
  -e "s/\$(MARKETING_VERSION)/${MARKETING_VERSION:-1.0}/g" \
  -e "s/\$(CURRENT_PROJECT_VERSION)/${CURRENT_PROJECT_VERSION:-1}/g" \
  "$ROOT/GuestRuntime/LiveProcess/Info.plist" > "$APPEX/Info.plist"

CORE="$ROOT/GuestRuntime/Core"
LIVE="$CORE/LiveContainer"
xcrun clang \
  -arch arm64 "${MIN_FLAGS[@]}" \
  -fobjc-arc -fmodules -fcommon \
  -DGT_LIVE_PROCESS=1 \
  -isysroot "$SDK" \
  "${INCLUDES[@]}" \
  -framework Foundation -framework UIKit -framework Security -framework AVFoundation \
  -Wl,-undefined,dynamic_lookup \
  -Wl,-e,_NSExtensionMain \
  "$ROOT/GuestRuntime/LiveProcess/main.m" \
  "$CORE/GTBackgroundKeepAlive.m" \
  "$LIVE/LCBootstrap.m" \
  "$LIVE/LCSharedUtils.m" \
  "$LIVE/LCMachOUtils.m" \
  "$LIVE/Localization.m" \
  "$CORE/GTGuestSceneDelegate.m" \
  "$LIVE/dyld_bypass_validation.m" \
  "$LIVE/utils.m" \
  "$LIVE"/Tweaks/*.m \
  "$LIVE/Tweaks/mach_excServer.c" \
  "$LIVE"/LivePlugInSupport/*.m \
  "$CORE/litehook/src/litehook.c" \
  -o "$APPEX/GTLiveProcess"
codesign --force --sign - "$APPEX" >/dev/null 2>&1 || true
