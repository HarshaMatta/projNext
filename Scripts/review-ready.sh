#!/bin/zsh
set -euo pipefail

script_dir=${0:A:h}
repo_root=${script_dir:h}
project_path="$repo_root/Next/Next.xcodeproj"
derived_path="/tmp/NextReviewReady"
archive_root=$(mktemp -d /tmp/NextReviewReadyArchives.XXXXXX)
mac_archive="$archive_root/Next-macOS.xcarchive"
ios_archive="$archive_root/Next-iOS.xcarchive"
mac_app="$mac_archive/Products/Applications/Next.app"
mac_info="$mac_app/Contents/Info.plist"
widget_info="$mac_app/Contents/PlugIns/nextWidgetExtension.appex/Contents/Info.plist"

pass() { print "PASS  $1" }
fail() { print -u2 "FAIL  $1"; exit 1 }
require_equal() {
    local actual=$1
    local expected=$2
    local label=$3
    [[ "$actual" == "$expected" ]] || fail "$label (expected '$expected', found '$actual')"
    pass "$label"
}

print "Next Review Ready"
print "Derived data: $derived_path"
print "Archives: $archive_root"

rtk xcodebuild \
    -project "$project_path" \
    -scheme Next \
    -destination "platform=macOS" \
    -derivedDataPath "$derived_path" \
    -parallel-testing-enabled YES \
    -only-testing:NextTests \
    test
pass "macOS unit tests"

rtk xcodebuild \
    -project "$project_path" \
    -scheme Next \
    -destination "platform=macOS" \
    -derivedDataPath "$derived_path" \
    -parallel-testing-enabled NO \
    -only-testing:NextUITests \
    test
pass "macOS UI tests"

rtk xcodebuild \
    -project "$project_path" \
    -scheme Next \
    -configuration Release \
    -destination "generic/platform=macOS" \
    -derivedDataPath "$derived_path" \
    -archivePath "$mac_archive" \
    CODE_SIGNING_ALLOWED=NO \
    archive
pass "macOS unsigned Release archive"

rtk xcodebuild \
    -project "$project_path" \
    -scheme Next \
    -configuration Release \
    -destination "generic/platform=iOS" \
    -derivedDataPath "$derived_path" \
    -archivePath "$ios_archive" \
    CODE_SIGNING_ALLOWED=NO \
    archive
pass "iOS unsigned Release archive"

[[ -f "$mac_info" ]] || fail "macOS Info.plist missing"
[[ -f "$widget_info" ]] || fail "widget Info.plist missing"
[[ -f "$mac_app/Contents/Resources/PrivacyInfo.xcprivacy" ]] || fail "privacy manifest missing from macOS bundle"
[[ -f "$mac_app/Contents/PlugIns/nextWidgetExtension.appex/Contents/Resources/PrivacyInfo.xcprivacy" ]] || fail "privacy manifest missing from widget bundle"
pass "app and widget privacy manifests embedded"

require_equal "$(rtk plutil -extract CFBundleIdentifier raw "$mac_info")" "com.matta.Next" "app bundle identifier"
require_equal "$(rtk plutil -extract CFBundleShortVersionString raw "$mac_info")" "1.0" "marketing version"
require_equal "$(rtk plutil -extract CFBundleVersion raw "$mac_info")" "5" "build number"
require_equal "$(rtk plutil -extract CFBundleDisplayName raw "$widget_info")" "Next" "widget display name"

for key in UIApplicationSupportsIndirectInputEvents UIStatusBarStyle UISupportedInterfaceOrientations UISupportedInterfaceOrientations~ipad UISupportedInterfaceOrientations~iphone; do
    if rtk plutil -extract "$key" raw "$mac_info" >/dev/null 2>&1; then
        fail "iOS-only key present in macOS Info.plist: $key"
    fi
done
pass "macOS Info.plist excludes iOS-only keys"

entitlements="$repo_root/Next/Next/Next-macOS.entitlements"
require_equal "$(rtk /usr/libexec/PlistBuddy -c 'Print :com.apple.security.personal-information.calendars' "$entitlements")" "true" "macOS Calendar entitlement"

if rtk rg -q 'xros|xrsimulator|TARGETED_DEVICE_FAMILY = "1,2,7"' "$repo_root/Next/Next.xcodeproj/project.pbxproj"; then
    fail "visionOS remains enabled in project settings"
fi
pass "shipping platforms limited to iOS and macOS"

print "READY  Archive checks, screenshots, and manual window-state verification may proceed."
