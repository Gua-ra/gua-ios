#!/bin/bash
# Test branch only. Usage: iphone_duo.sh inspect | build | capture
set -uo pipefail
OUT=duo-output
# Outside the repository, because the SwiftFormat build phase checks every file in it.
DERIVED_DATA="$RUNNER_TEMP/duo"
APP_FOLDER="$RUNNER_TEMP/duo-app"
mkdir -p "$OUT"

find_duo() {
    xcrun simctl list -j devices available | jq -r '[.devices | to_entries[] | select(.key | test("iOS-27-1$")) | .value[] | select(.name == "iPhone Duo") | .udid][0] // empty'
}

boot_duo() {
    DUO="$(find_duo)"
    if [ -z "$DUO" ]; then
        echo "::error::No iPhone Duo simulator with iOS 27.1."
        xcrun simctl list runtimes
        exit 1
    fi
    xcrun simctl boot "$DUO" 2>/dev/null
    xcrun simctl bootstatus "$DUO" > /dev/null
}

inspect() {
    ls -d /Applications/Xcode_27*.app
    xcodebuild -version
    xcrun simctl list runtimes
    xcrun simctl list devicetypes | grep -i duo
    xcrun simctl help > "$OUT/simctl-help.txt" 2>&1
    for command in ui io status_bar device posture hinge fold; do
        xcrun simctl help "$command" > "$OUT/simctl-help-$command.txt" 2>&1
    done
    xcrun devicectl help device > "$OUT/devicectl-help.txt" 2>&1
    strings - "$(xcrun -f simctl)" | grep -iE "fold|hinge|posture" | sort -u > "$OUT/simctl-strings.txt"
    grep -rliE "hinge|posture" "$DEVELOPER_DIR/Library/PrivateFrameworks/SimulatorKit.framework" /Library/Developer/PrivateFrameworks/CoreSimulator.framework "$DEVELOPER_DIR/usr/bin" "$DEVELOPER_DIR/Applications" 2>/dev/null | head -40 > "$OUT/files-with-posture.txt"
    local platform="$DEVELOPER_DIR/Platforms/iPhoneSimulator.platform/Developer"
    cp "$(find "$platform/Library" -name XCUIDevice.h | head -n 1)" "$OUT/"
    grep -rnE -i "posture|hinge|foldable|unfold" "$platform/Library/Frameworks/XCUIAutomation.framework" --include='*.h' --include='*.swiftinterface' | cut -c1-300 > "$OUT/xcuiautomation.txt"
    grep -rnE -i "posture|hinge|reservedRegion|toolbarVerticalEdge" "$platform/SDKs/iPhoneSimulator.sdk/System/Library/Frameworks/"{UIKit,SwiftUI,SwiftUICore}.framework --include='*.h' --include='arm64-apple-ios-simulator.swiftinterface' | cut -c1-300 > "$OUT/sdk.txt"
    boot_duo
    xcrun simctl io "$DUO" enumerate > "$OUT/displays.txt" 2>&1
    sleep 20
    xcrun simctl io "$DUO" screenshot "$OUT/default.png"
    for display in 1 2 3; do
        xcrun simctl io "$DUO" screenshot --display="$display" "$OUT/display-$display.png"
    done
    head -50 "$OUT/simctl-strings.txt" "$OUT/files-with-posture.txt"
    grep -iE "fold|hinge|posture" "$OUT"/*help*.txt
    exit 0
}

build() {
    xcodebuild -version
    xcodebuild -project Gua.xcodeproj -scheme Gua -configuration Debug -derivedDataPath "$DERIVED_DATA" \
        -disableAutomaticPackageResolution -skipMacroValidation -skipPackagePluginValidation \
        -destination "generic/platform=iOS Simulator" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
        COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf build > "$RUNNER_TEMP/build.log" 2>&1
    local result=$?
    grep -E "error:|^\*\* BUILD" "$RUNNER_TEMP/build.log" | sort -u | tee "$OUT/build-result.txt" | head -40
    tail -n 12 "$RUNNER_TEMP/build.log"
    [ $result -eq 0 ] || exit $result
    mkdir -p "$APP_FOLDER"
    cp -R "$DERIVED_DATA/Build/Products/Debug-iphonesimulator/"*.app "$APP_FOLDER/"
}

# Usage: shot <name> <light|dark> [VARIABLE=value ...]
shot() {
    local name="$1" appearance="$2" variables=()
    shift 2
    for variable in "$@"; do variables+=("SIMCTL_CHILD_DUO_$variable"); done
    xcrun simctl ui "$DUO" appearance "$appearance"
    printf '%s' '{"mode":{"tests":{}},"signal":{"ready":{}}}' > "/Users/Shared/UITestsSignalling-iPhone-Duo"
    env SIMCTL_CHILD_UI_TESTS_SCREEN=userSessionSpacesFlow ${variables[@]+"${variables[@]}"} \
        xcrun simctl launch --terminate-running-process "$DUO" global.gua
    sleep 8
    xcrun simctl io "$DUO" screenshot "$OUT/$name.png"
    if [[ " $* " == *" TURN="* ]]; then
        sleep 7
        xcrun simctl io "$DUO" screenshot "$OUT/$name-turned.png"
    fi
}

capture() {
    boot_duo
    xcrun simctl install "$DUO" "$(find "$APP_FOLDER" -maxdepth 1 -name "*.app" | head -n 1)" || exit 1
    xcrun simctl io "$DUO" enumerate > "$OUT/displays.txt" 2>&1
    sleep 20
    shot warm-up light
    shot default-empty light
    shot default-chat light ROOM=chat
    for orientation in landscape portrait; do
        shot "$orientation-empty" light ORIENTATION=$orientation
        shot "$orientation-chat" light ORIENTATION=$orientation ROOM=chat
        shot "$orientation-details" light ORIENTATION=$orientation ROOM=details
        shot "$orientation-sunset" light ORIENTATION=$orientation ROOM=chat THEME=sunset
        shot "$orientation-photo-dark" dark ORIENTATION=$orientation ROOM=chat THEME=photo
        shot "$orientation-hidden-sidebar" light ORIENTATION=$orientation ROOM=chat SIDEBAR=hidden
    done
    shot turn-from-landscape light ORIENTATION=landscape ROOM=chat SCROLL=1 TURN=portrait
    shot turn-from-portrait light ORIENTATION=portrait ROOM=chat SCROLL=1 TURN=landscape
    ls "$OUT"
}

"$1"
