#!/bin/bash
# Test branch only. Usage: iphone_duo.sh inspect | build | capture
set -uo pipefail
OUT=duo-output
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
    xcodebuild -project Gua.xcodeproj -scheme Gua -configuration Debug -derivedDataPath build/duo \
        -disableAutomaticPackageResolution -skipMacroValidation -skipPackagePluginValidation \
        -destination "generic/platform=iOS Simulator" ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
        COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf build > "$OUT/build.log" 2>&1
    local result=$?
    grep -E "error:|BUILD" "$OUT/build.log" | sort -u | head -40
    return $result
}

# Usage: shot <name> <light|dark> <theme> <room> [landscape|portrait]
shot() {
    xcrun simctl ui "$DUO" appearance "$2"
    printf '%s' '{"mode":{"tests":{}},"signal":{"ready":{}}}' > "/Users/Shared/UITestsSignalling-iPhone-Duo"
    SIMCTL_CHILD_DUO_ORIENTATION="${5-}" SIMCTL_CHILD_DUO_THEME="$3" SIMCTL_CHILD_DUO_ROOM="$4" SIMCTL_CHILD_UI_TESTS_SCREEN=userSessionSpacesFlow \
        xcrun simctl launch --terminate-running-process "$DUO" global.gua
    sleep 9
    xcrun simctl io "$DUO" screenshot "$OUT/$1.png"
}

capture() {
    boot_duo
    xcrun simctl install "$DUO" "$(find build/duo/Build/Products/Debug-iphonesimulator -maxdepth 1 -name "*.app" | head -n 1)" || exit 1
    xcrun simctl io "$DUO" enumerate > "$OUT/displays.txt" 2>&1
    sleep 20
    shot warm-up light stock none
    shot empty light stock none
    shot chat light stock chat
    shot details light stock details
    shot sunset light sunset chat
    shot photo-dark dark photo chat
    shot landscape-empty light stock none landscape
    shot landscape-chat light stock chat landscape
    shot portrait-empty light stock none portrait
    shot portrait-chat light stock chat portrait
    ls "$OUT"
}

"$1"
