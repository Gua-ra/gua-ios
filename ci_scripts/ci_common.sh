#!/bin/sh

# Return on failures
# Fail when expanding unset variables
# Trace each command before executing it
set -eEu

install_xcode_cloud_brew_dependencies () {
    brew update && brew install xcodegen pkl getsentry/tools/sentry-cli
}

setup_github_actions_environment() {
    xcode_select_for_github_actions
    
    unset HOMEBREW_NO_INSTALL_FROM_API
    export HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1
    
    brew update && brew install xcodegen swiftlint git-lfs pkl
}

use_pinned_swiftformat() {
    # The tools' lint step runs the first swiftformat on PATH, so it must be the BuildTools pin rather than Homebrew's.
    swift build --package-path BuildTools -c release --product swiftformat
    swift build --package-path BuildTools -c release --show-bin-path >> "$GITHUB_PATH"
}

setup_github_actions_translations_environment() {
    xcode_select_for_github_actions
    
    unset HOMEBREW_NO_INSTALL_FROM_API
    export HOMEBREW_NO_INSTALLED_DEPENDENTS_CHECK=1

    brew update && brew install swiftgen mint localazy/tools/localazy

    mint install Asana/locheck
}

xcode_select_for_github_actions() {
    # We need to select it globally for our custom tools to use the same Xcode version.
    # The project needs the iOS 27 SDK: prefer the pinned release, otherwise the newest Xcode 27 on the image.
    local xcode_app
    xcode_app="$(ls -d /Applications/Xcode_27.app 2>/dev/null || true)"
    if [ -z "$xcode_app" ]; then
        xcode_app="$(ls -d /Applications/Xcode_27*.app 2>/dev/null | sort -V | tail -n1 || true)"
    fi
    if [ -z "$xcode_app" ]; then
        echo "::error::No Xcode 27.x on this runner. Available: $(ls -d /Applications/Xcode_*.app 2>/dev/null | tr '\n' ' ')" >&2
        return 1
    fi
    sudo xcode-select -s "$xcode_app"
    xcodebuild -version
}

# Usage: install_ios_simulator_runtime <iOS version>
install_ios_simulator_runtime() {
    # GitHub's macOS images don't always ship the simulator runtime the test targets are pinned to.
    if ! xcrun simctl list runtimes | grep -q "iOS $1"; then
        xcodebuild -downloadPlatform iOS -buildVersion "$1"
    fi
    if ! xcrun simctl list runtimes | grep -q "iOS $1"; then
        echo "::error::The iOS $1 simulator runtime is not available." >&2
        xcrun simctl list runtimes >&2
        return 1
    fi
}

# Usage: ensure_ios_simulator "<device name>" <device type identifier> <iOS version>
ensure_ios_simulator() {
    local runtime_id
    runtime_id="$(xcrun simctl list -j runtimes | jq -r --arg prefix "com.apple.CoreSimulator.SimRuntime.iOS-$(echo "$3" | tr . -)" '.runtimes[] | select(.identifier | startswith($prefix)) | .identifier' | head -n 1)"
    if ! xcrun simctl list -j devices | jq -e --arg rt "$runtime_id" --arg name "$1" '.devices[$rt] // [] | map(select(.name == $name)) | length > 0' > /dev/null; then
        xcrun simctl create "$1" "$2" "$runtime_id"
    fi
}

# Switches off services on GitHub's throwaway Macs that compete with the simulator for memory and disk.
# ReportCrash stays on, as test results include its crash reports.
quiet_github_mac() {
    if [ "${GITHUB_ACTIONS:-}" != "true" ]; then
        echo "Only for GitHub's Macs." >&2
        return 1
    fi

    csrutil status || true
    sudo mdutil -a -i off || true

    local service
    for service in com.apple.spindump com.apple.warmd; do
        sudo launchctl disable "system/$service" || true
        sudo launchctl bootout "system/$service" || true
    done
    for service in com.apple.siriactionsd com.apple.siriinferenced; do
        launchctl disable "gui/$(id -u)/$service" || true
        launchctl bootout "gui/$(id -u)/$service" || true
    done
}

# Usage: quiet_ios_simulator "<device name>" <iOS version>
# Switches off simulator services the tests don't use: push, widgets and wallpapers, Siri, media analysis, health, home
# and calendars. The simulator must be shut down, as launchd reads this file when it boots.
quiet_ios_simulator() {
    local udid store service
    udid="$(xcrun simctl list -j devices | jq -r --arg prefix "com.apple.CoreSimulator.SimRuntime.iOS-$(echo "$2" | tr . -)" --arg name "$1" '[.devices | to_entries[] | select(.key | startswith($prefix)) | .value[] | select(.name == $name)][0].udid // empty')"
    if [ -z "$udid" ]; then
        echo "::error::There is no $1 simulator with iOS $2." >&2
        return 1
    fi

    store="/private/var/tmp/com.apple.CoreSimulator.SimDevice.$udid"
    mkdir -p "$store"
    for service in apsd chronod PosterBoard siriactionsd siriinferenced siriknowledged intelligenceplatformd \
        knowledgeconstructiond suggestd photoanalysisd mediaanalysisd healthd homed amsengagementd remindd calaccessd; do
        /usr/libexec/PlistBuddy -c "Delete :com.apple.$service" "$store/disabled.plist" > /dev/null 2>&1 || true
        /usr/libexec/PlistBuddy -c "Add :com.apple.$service bool true" "$store/disabled.plist" > /dev/null
    done
}

print_load() {
    echo "$(date -u +%H:%M:%SZ) load$(sysctl -n vm.loadavg | tr -d '{}')| $(ps -A | wc -l | tr -d ' ') processes" \
        "| swap $(sysctl -n vm.swapusage | awk '{print $6}') | $(ps -A -r -o %cpu=,comm= | head -n 4 | awk '{cpu = $1; $1 = ""; sub(/^ (.*\/)?/, ""); print $0 " " cpu "%"}' | paste -s -d , -)"
}

# Prints the load every minute until the calling shell exits.
start_printing_load() {
    # The output of sleep is redirected so that it can't keep the step open after the tests end.
    (set +e; while true; do print_load; sleep 60 > /dev/null 2>&1; done) &
    # shellcheck disable=SC2064
    trap "kill $!" EXIT
}

generate_what_to_test_notes() {
    if [[ -d "$CI_APP_STORE_SIGNED_APP_PATH" ]]; then
        TESTFLIGHT_DIR_PATH=TestFlight
        TESTFLIGHT_NOTES_FILE_NAME=WhatToTest.en-US.txt
        
        LATEST_TAG=""
        if [ "$CI_WORKFLOW" = "Release" ]; then
            # Use -v to invert grep, searching for non-nightlies
            LATEST_TAG=$(git tag --sort=-creatordate | grep -v 'nightly' | head -n1)
        elif [ "$CI_WORKFLOW" = "Nightly" ]; then
            LATEST_TAG=$(git tag --sort=-creatordate | grep 'nightly' | head -n1)
        fi

        if [[ -z "$LATEST_TAG" ]]; then
            echo "generate_what_to_test_notes: Failed fetching previous tag"
            return 0 # Continue even though this failed
        fi

        echo "generate_what_to_test_notes: latest tag is $LATEST_TAG"

        mkdir $TESTFLIGHT_DIR_PATH

        NOTES="$(git log --pretty='- %an: %s' "$LATEST_TAG"..HEAD)"

        echo "generate_what_to_test_notes: Generated notes:\n"$NOTES""

        echo "$NOTES" > $TESTFLIGHT_DIR_PATH/$TESTFLIGHT_NOTES_FILE_NAME
    fi
}

fetch_unshallow_repository() {
    # Xcode Cloud shallow clones the repo. We need to deepen it to fetch tags, commit history and be able to rebase main on develop at the end of releases.
    git fetch --unshallow --quiet
}
