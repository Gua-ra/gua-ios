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
    for angle in 180 0 180; do
        hinge "$angle"
        sleep 8
        xcrun simctl launch "$DUO" com.apple.Preferences
        sleep 12
        capture_displays "hinge-$angle"
    done
    DEVELOPER_DIR=/Applications/Xcode_27.3_Release_Candidate.app/Contents/Developer xcrun devicectl device info displays --device "$DUO" --json-output "$OUT/displays.json" > /dev/null
    xcrun simctl shutdown "$DUO"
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

# 0 is closed, 90 is half open, 180 is open.
hinge() {
    xcrun simctl spawn "$DUO" "$RUNNER_TEMP/hinge" "$1"
}

# The inner display is 951x669 points. The layout is written 22 seconds after the start of the app.
open_duo() {
    for _ in 1 2 3; do
        hinge 180
        sleep 8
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
shot() {
    local name="$1" appearance="$2" variables=()
    shift 2
    for variable in "$@"; do variables+=("SIMCTL_CHILD_DUO_$variable"); done
    xcrun simctl ui "$DUO" appearance "$appearance"
    printf '%s' '{"mode":{"tests":{}},"signal":{"ready":{}}}' > "/Users/Shared/UITestsSignalling-iPhone-Duo"
    env SIMCTL_CHILD_UI_TESTS_SCREEN=userSessionSpacesFlow ${variables[@]+"${variables[@]}"} \
        xcrun simctl launch --terminate-running-process "$DUO" global.gua
    sleep 14
    capture_displays "$name"
    if [[ " $* " == *" TURN=hinge"* ]]; then
        sleep 12
        hinge "$HINGE_TARGET"
        sleep 24
        capture_displays "$name-turned"
    elif [[ " $* " == *" TURN="* ]]; then
        sleep 28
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
    shot hidden-turn light ORIENTATION=portrait ROOM=chat SIDEBAR=hidden TURN=landscape
    shot turn-without-fix light ORIENTATION=landscape ROOM=chat SCROLL=1 TURN=portrait WITHOUT_FIX=1
    HINGE_TARGET=0
    shot close-from-landscape light ORIENTATION=landscape ROOM=chat SCROLL=1 TURN=hinge
    hinge 180; sleep 8
    shot close-from-portrait light ORIENTATION=portrait ROOM=chat SCROLL=1 TURN=hinge
    hinge 180; sleep 8
    shot close-without-fix light ORIENTATION=portrait ROOM=chat SCROLL=1 TURN=hinge WITHOUT_FIX=1
    # The device is closed now.
    HINGE_TARGET=180
    shot open-without-fix light ORIENTATION=portrait ROOM=chat SCROLL=1 TURN=hinge WITHOUT_FIX=1
    hinge 0; sleep 8
    shot open-in-portrait light ORIENTATION=portrait ROOM=chat SCROLL=1 TURN=hinge
    hinge 0; sleep 8
    shot open-in-landscape light ORIENTATION=landscape ROOM=chat SCROLL=1 TURN=hinge
    HINGE_TARGET=90
    shot half-open-from-landscape light ORIENTATION=landscape ROOM=chat SCROLL=1 TURN=hinge
    hinge 180; sleep 8
    shot half-open-from-portrait light ORIENTATION=portrait ROOM=chat SCROLL=1 TURN=hinge
    hinge 180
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
    tail -n +1 -f "$log" | grep --line-buffered -E "$TEST_RESULTS" | tee -a "$OUT/unit-tests.txt" &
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
    pkill -f "tail -n +1 -f $log"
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
    run_tests view-model 8 test-without-building "${options[@]}" -only-testing:UnitTests/TimelineViewModelTests || result=1
    export TEST_RUNNER_DUO_WITHOUT_FIX=1
    run_tests without-fix 12 test-without-building "${options[@]}" -only-testing:UnitTests/TimelineReadingPositionTests
    exit $result
}

"$1"
