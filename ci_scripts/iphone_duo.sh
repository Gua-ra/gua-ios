#!/bin/bash
# Test branch only. Usage: iphone_duo.sh inspect | build | capture | unit_tests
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

# Checks before the long build that the hinge can be moved.
inspect() {
    xcrun simctl list devices available | grep -E "^--|Duo"
    grep -rlE "XCUIHinge" /Applications/Xcode_27.3_Release_Candidate.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/Library --include="*.h" --include="*.swiftinterface" \
        | while read -r file; do echo "=== $file"; grep -nE -B 3 -A 12 "XCUIHinge" "$file"; done | head -150 > "$OUT/hinge-api.txt"
    boot_duo
    build_hinge
    device 180
    build_sample
    for position in tall wide; do
        device $position
        sample_app $position-default
        sample_app $position-push PUSH=1
        sample_app $position-spaces TAB=1
        for mode in swiftui range uikit; do
            for width in 250 280 300; do sample_app $position-$mode-$width MODE=$mode WIDTH=$width; done
        done
    done
    device tall
    sample_app tall-swiftui-280-push MODE=swiftui WIDTH=280 PUSH=1
    sample_app tall-swiftui-280-spaces MODE=swiftui WIDTH=280 TAB=1
    cat "$OUT/sample.txt"
    DEVELOPER_DIR=/Applications/Xcode_27.3_Release_Candidate.app/Contents/Developer xcrun devicectl device info displays --device "$DUO" --json-output "$OUT/displays.json" > /dev/null
    xcrun simctl shutdown "$DUO"
    exit 0
}

# A small app with the same containers as Gua. It shows within minutes how the system arranges the columns.
build_sample() {
    local app="$RUNNER_TEMP/Sample.app"
    mkdir -p "$app"
    cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>global.gua.duosample</string>
<key>CFBundleName</key><string>Sample</string>
<key>CFBundleExecutable</key><string>Sample</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSRequiresIPhoneOS</key><true/>
<key>MinimumOSVersion</key><string>27.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
</dict></plist>
PLIST
    xcrun -sdk iphonesimulator swiftc -parse-as-library -target arm64-apple-ios27.0-simulator ci_scripts/iphone_duo_sample.swift -o "$app/Sample" || exit 1
    codesign --force --sign - "$app"
    xcrun simctl install "$DUO" "$app" || exit 1
}

# Usage: sample_app <name> [VARIABLE=value ...]
sample_app() {
    local name="$1" variables=()
    shift
    for variable in "$@"; do variables+=("SIMCTL_CHILD_SAMPLE_$variable"); done
    env ${variables[@]+"${variables[@]}"} xcrun simctl launch --terminate-running-process "$DUO" global.gua.duosample
    sleep 9
    capture_displays "sample-$name"
    rm -f "$OUT/sample-$name-outer.png"
    { echo "== $name"; cat "$(xcrun simctl get_app_container "$DUO" global.gua.duosample data)/Documents/sample.txt"; } >> "$OUT/sample.txt"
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

# The simulator has an inner display (2007x2853) and an outer display (1398x2034). Only one of them is in use.
capture_displays() {
    local name="$1" list inner outer
    list="$(xcrun simctl io "$DUO" screenshot "$RUNNER_TEMP/unused.png" 2>&1)"
    inner="$(sed -n 's/.*--display=\([0-9]*\).* 2007x2853.*/\1/p' <<< "$list" | head -n 1)"
    outer="$(sed -n 's/.*--display=\([0-9]*\).* 1398x2034.*/\1/p' <<< "$list" | head -n 1)"
    if [ -z "$inner" ] || [ -z "$outer" ]; then
        echo "::error::Displays not found: $list"
        exit 1
    fi
    xcrun simctl io "$DUO" screenshot --display="$inner" "$OUT/$name.png" 2>&1 | grep -v "Detected file type"
    xcrun simctl io "$DUO" screenshot --display="$outer" "$OUT/$name-outer.png" 2>&1 | grep -v "Detected file type"
    if [ ! -s "$OUT/$name.png" ] && [ ! -s "$OUT/$name-outer.png" ]; then
        echo "::error::No screenshot of $name"
        exit 1
    fi
}

build_hinge() {
    xcrun -sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=27.0 -O1 ci_scripts/iphone_duo_hinge.c \
        -framework IOKit -framework CoreFoundation -o "$RUNNER_TEMP/hinge" || exit 1
}

# Usage: device <0 (closed) | 90 (half open) | 180 (open) | wide | tall | home>
# "wide" and "tall" describe the inner display. They are the portrait and the landscape orientation of the closed device.
# "home" opens another app and returns.
device() {
    if [ "$1" = home ]; then
        xcrun simctl launch "$DUO" com.apple.Preferences
        sleep 6
        xcrun simctl launch "$DUO" global.gua
        sleep "${2:-6}"
        return
    fi
    local position="$1"
    [ "$position" = wide ] && position=portrait
    [ "$position" = tall ] && position=landscape-left
    xcrun simctl spawn "$DUO" "$RUNNER_TEMP/hinge" "$position"
    sleep "${2:-6}"
}

# The inner display is 951x669 points. The layout is written 22 seconds after the start of the app.
open_duo() {
    for _ in 1 2 3; do
        device 180
        shot warm-up light
        sleep 25
        collect_layout warm-up
        grep -qE "^warm-up .*bounds \((951|669)" "$OUT/layout.txt" && return
    done
    echo "::error::The inner display is not in use."
    cat "$OUT/layout.txt"
    exit 1
}

# Usage: shot <name> <light|dark> [VARIABLE=value ...]
# TURN="<action> [<action>]" calls device() while the app is open. RECORD=<display> records a video of it.
RECORD=""
shot() {
    local name="$1" appearance="$2" variables=() actions=""
    shift 2
    for variable in "$@"; do [[ "$variable" == TURN=* ]] && actions="${variable#TURN=}"; done
    for variable in "$@"; do variables+=("SIMCTL_CHILD_DUO_$variable"); done
    xcrun simctl ui "$DUO" appearance "$appearance"
    printf '%s' '{"mode":{"tests":{}},"signal":{"ready":{}}}' > "/Users/Shared/UITestsSignalling-iPhone-Duo"
    env SIMCTL_CHILD_UI_TESTS_SCREEN=userSessionSpacesFlow ${variables[@]+"${variables[@]}"} \
        xcrun simctl launch --terminate-running-process "$DUO" global.gua
    sleep 14
    capture_displays "$name"
    if [ -n "$actions" ]; then
        sleep 12
        local recorder=""
        if [ -n "$RECORD" ]; then
            xcrun simctl io "$DUO" recordVideo --display="$RECORD" --codec=h264 --force "$OUT/$name.mp4" > /dev/null 2>&1 &
            recorder=$!
            sleep 2
        fi
        for action in $actions; do device "$action" 8; done
        [ -n "$recorder" ] && kill -INT "$recorder" && wait "$recorder"
        sleep 14
        capture_displays "$name-turned"
    fi
    collect_layout "$name"
}

collect_layout() {
    local name="$1" log
    log="$(xcrun simctl get_app_container "$DUO" global.gua data)/Documents/duo-log.txt"
    [ -f "$log" ] && sed "s/^/$name /" "$log" >> "$OUT/layout.txt" && rm "$log"
    return 0
}

capture() {
    boot_duo
    xcrun simctl install "$DUO" "$(find "$APP_FOLDER" -maxdepth 1 -name "*.app" | head -n 1)" || exit 1
    xcrun simctl io "$DUO" enumerate > "$OUT/displays.txt" 2>&1
    wait_for_idle
    open_duo
    for orientation in portrait landscape-left; do
        device $orientation
        shot "$orientation-empty" light
        shot "$orientation-chat" light ROOM=chat
        shot "$orientation-details" light ROOM=details
        shot "$orientation-sunset" light ROOM=chat THEME=sunset
        shot "$orientation-photo-dark" dark ROOM=chat THEME=photo
        shot "$orientation-hidden-list" light ROOM=chat SIDEBAR=hidden
        shot "$orientation-open-list" light ROOM=chat SIDEBAR=open
        shot "$orientation-same-chat" light ROOM=chat SIDEBAR=open THEN=chat
        shot "$orientation-same-chat-details" light ROOM=chat SIDEBAR=open THEN=details
        shot "$orientation-spaces" light TAB=1
        shot "$orientation-search" light TAB=2
    done
    shot turn-to-portrait light ROOM=chat SCROLL=1 TURN=portrait
    shot turn-to-landscape light ROOM=chat SCROLL=1 TURN=landscape-left
    shot turn-hidden-list light ROOM=chat SIDEBAR=hidden TURN=portrait
    device landscape-left
    shot turn-hidden-list-twice light ROOM=chat SIDEBAR=hidden TURN="portrait landscape-left"
    shot turn-list-twice light ROOM=chat TURN="portrait landscape-left"
    device portrait
    shot background-empty light TURN=home
    shot background-open-list light ROOM=chat SIDEBAR=open TURN=home
    shot turn-open-list-twice light ROOM=chat SIDEBAR=open TURN="landscape-left portrait"
    shot turn-empty light TURN=landscape-left
    device portrait
    shot half-open-portrait-empty light TURN=90
    device 180
    shot half-open-portrait light ROOM=chat SCROLL=1 TURN=90
    device 180
    shot close-and-open-portrait light ROOM=chat SCROLL=1 TURN="0 180"
    RECORD=1
    shot close-portrait light ROOM=chat SCROLL=1 TURN=0
    RECORD=3
    shot open-portrait light ROOM=chat SCROLL=1 TURN=180
    device 0
    shot open-portrait-empty light TURN=180
    device landscape-left
    RECORD=1
    shot close-landscape light ROOM=chat SCROLL=1 TURN=0
    device landscape-left
    RECORD=3
    shot open-landscape light ROOM=chat SCROLL=1 TURN=180
    RECORD=""
    shot close-and-open-landscape light ROOM=chat SCROLL=1 TURN="0 180"
    cat "$OUT/layout.txt"
    ls "$OUT"
}

# Usage: run_tests <name> <minutes> <xcodebuild arguments ...>
# Shows the results during the run. When the time is over, it saves what the app is doing and stops the run.
run_tests() {
    local log="$RUNNER_TEMP/$1.log" name="$1" seconds=$(($2 * 60)) pid watcher result
    shift 2
    echo "=== $name" | tee -a "$OUT/unit-tests.txt"
    : > "$log"
    xcodebuild "$@" > "$log" 2>&1 &
    pid=$!
    tail -n +1 -f "$log" > >(grep --line-buffered -E "$TEST_RESULTS" | tee -a "$OUT/unit-tests.txt") &
    watcher=$!
    while kill -0 $pid 2>/dev/null && [ $seconds -gt 0 ]; do
        sleep 5
        seconds=$((seconds - 5))
    done
    if kill -0 $pid 2>/dev/null; then
        echo "::error::$name did not end in time."
        sample "$(pgrep -f 'Gua.app/Gua' | head -n 1)" 5 -file "$OUT/unit-tests-$name-sample.txt" > /dev/null 2>&1
        xcrun simctl io "$DUO" screenshot --display=1 "$OUT/unit-tests-$name.png" > /dev/null 2>&1
        kill $pid
    fi
    wait $pid
    result=$?
    sleep 2
    kill $watcher
    wait $watcher 2>/dev/null
    tail -n 3000 "$log" > "$OUT/unit-tests-$name.log"
    return $result
}

unit_tests() {
    TEST_RESULTS='✘|✔|Test run with|^\*\* (TEST|BUILD)|error:|Fatal error|encountered an error|Testing started'
    DUO="$(find_duo)"
    local result options=(-project Gua.xcodeproj -scheme UnitTests -derivedDataPath "$DERIVED_DATA"
        -disableAutomaticPackageResolution -skipMacroValidation -skipPackagePluginValidation
        -destination "platform=iOS Simulator,id=$DUO" -parallel-testing-enabled NO -enableCodeCoverage NO
        COMPILER_INDEX_STORE_ENABLE=NO DEBUG_INFORMATION_FORMAT=dwarf)
    run_tests build 40 build-for-testing "${options[@]}" || exit 1
    run_tests with-fix 12 test-without-building "${options[@]}" -only-testing:UnitTests/TimelineReadingPositionTests
    result=$?
    run_tests view-model 8 test-without-building "${options[@]}" \
        -only-testing:UnitTests/TimelineViewModelTests -only-testing:UnitTests/NavigationSplitCoordinatorTests || result=1
    export TEST_RUNNER_DUO_WITHOUT_FIX=1
    run_tests without-fix 12 test-without-building "${options[@]}" -only-testing:UnitTests/TimelineReadingPositionTests
    exit $result
}

"$1"
