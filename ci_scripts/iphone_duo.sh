#!/bin/bash
# Test branch only. Usage: iphone_duo.sh inspect | build | capture
set -uo pipefail
OUT=duo-output
# Outside the repository, because the SwiftFormat build phase checks every file in it.
DERIVED_DATA="$RUNNER_TEMP/duo"
APP_FOLDER="$RUNNER_TEMP/duo-app"
mkdir -p "$OUT"

# Prefers iOS 27.2, because the iOS 27.0 and 27.1 simulators overload this runner image (actions/runner-images issue 15609).
find_duo() {
    for version in 27-2 27-1; do
        local udid
        udid="$(xcrun simctl list -j devices available | jq -r --arg version "iOS-$version" '[.devices | to_entries[] | select(.key | endswith($version)) | .value[] | select(.name == "iPhone Duo") | .udid][0] // empty')"
        [ -n "$udid" ] && echo "$udid" && return
    done
}

boot_duo() {
    DUO="$(find_duo)"
    if [ -z "$DUO" ]; then
        echo "::error::No iPhone Duo simulator."
        xcrun simctl list runtimes
        exit 1
    fi
    xcrun simctl boot "$DUO" 2>/dev/null
    xcrun simctl bootstatus "$DUO" > /dev/null
}

# Waits up to 12 minutes for the load that follows the simulator start to end.
wait_for_idle() {
    for _ in $(seq 72); do
        local load
        load="$(sysctl -n vm.loadavg | awk '{print int($2)}')"
        [ "$load" -lt 8 ] && break
        sleep 10
    done
    uptime
}

inspect() {
    xcrun simctl list devices available | grep -E "^--|Duo"
    for xcode in /Applications/Xcode_27.1.app /Applications/Xcode_27.2.app /Applications/Xcode_27.3_Release_Candidate.app; do
        for command in "simulate" "simulate hinge" "simulate posture" "simulate fold" "orientation set" "capture screenshot" "appResize"; do
            echo "=== $(basename "$xcode") $command"
            # shellcheck disable=SC2086
            DEVELOPER_DIR="$xcode/Contents/Developer" xcrun devicectl help device $command 2>&1
        done > "$OUT/devicectl-$(basename "$xcode" .app).txt"
    done
    grep -hiE "^===|hinge|posture|fold" "$OUT"/devicectl-*.txt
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
    sleep 14
    xcrun simctl io "$DUO" screenshot "$OUT/$name.png"
    if [[ " $* " == *" TURN="* ]]; then
        sleep 18
        xcrun simctl io "$DUO" screenshot "$OUT/$name-turned.png"
    fi
}

capture() {
    boot_duo
    xcrun simctl install "$DUO" "$(find "$APP_FOLDER" -maxdepth 1 -name "*.app" | head -n 1)" || exit 1
    xcrun simctl io "$DUO" enumerate > "$OUT/displays.txt" 2>&1
    wait_for_idle
    shot warm-up light
    sleep 20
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
