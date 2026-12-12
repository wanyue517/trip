#!/usr/bin/env bash
set -euo pipefail

mode="${1:-}"
case "$mode" in
    validate|upload) ;;
    *) echo "Usage: bash ci/testflight.sh validate [unsigned.ipa] | upload" >&2; exit 2 ;;
esac

umask 077
work_dir="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/trip-testflight.XXXXXX")"
keychain=""
installed_profile=""
cleanup() {
    if [[ -n "$installed_profile" ]]; then rm -f -- "$installed_profile"; fi
    if [[ -n "$keychain" ]]; then security delete-keychain "$keychain" >/dev/null 2>&1 || true; fi
    # Only remove files created below in the unique temporary directory.
    rm -f -- "$work_dir/distribution.p12" "$work_dir/distribution.mobileprovision" "$work_dir/profile.plist" "$work_dir/AuthKey.p8"
}
trap cleanup EXIT

archive="$work_dir/TripApp.xcarchive"
container=(-project TripApp.xcodeproj)
if [[ "${TRIP_USE_AMAP:-false}" == true ]]; then
    container=(-workspace TripApp.xcworkspace)
fi
archive_args=(
    "${container[@]}"
    -scheme TripApp
    -configuration Release
    -destination 'generic/platform=iOS'
    -archivePath "$archive"
)
if [[ "${TRIP_USE_AMAP:-false}" == true ]]; then
    archive_args+=('GCC_PREPROCESSOR_DEFINITIONS=$(inherited) TRIP_REQUIRE_AMAP=1')
    archive_args+=("TRIP_AMAP_IOS_KEY=${AMAP_IOS_KEY:-}" "TRIP_PRIVACY_POLICY_URL=${TRIP_PRIVACY_POLICY_URL:-}")
fi
check_archive() {
    local app="$archive/Products/Applications/TripApp.app"
    test -s "$app/Assets.car"
    /usr/libexec/PlistBuddy -c 'Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName' "$app/Info.plist" |
        grep -Fxq AppIcon
    /usr/libexec/PlistBuddy -c 'Print :NSAppTransportSecurity:NSExceptionDomains:47.98.55.249:NSExceptionAllowsInsecureHTTPLoads' "$app/Info.plist" |
        grep -Fxq true
    /usr/libexec/PlistBuddy -c 'Print :NSMicrophoneUsageDescription' "$app/Info.plist" | grep -q .
    /usr/libexec/PlistBuddy -c 'Print :NSSpeechRecognitionUsageDescription' "$app/Info.plist" | grep -q .
    if [[ "${TRIP_USE_AMAP:-false}" == true ]]; then
        test -d "$app/AMap.bundle"
    fi
}

package_unsigned_ipa() {
    local output="$1"
    local payload="$work_dir/Payload"
    local app="$payload/TripApp.app"
    local executable

    ditto "$archive/Products/Applications/TripApp.app" "$app"
    executable="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Info.plist")"
    /usr/libexec/PlistBuddy -c 'Print :DTPlatformName' "$app/Info.plist" | grep -Fxq iphoneos
    xcrun lipo "$app/$executable" -verify_arch arm64
    if codesign --display "$app" >/dev/null 2>&1; then
        codesign --remove-signature "$app"
    fi
    if codesign --display "$app" >/dev/null 2>&1 ||
        [[ -e "$app/_CodeSignature" || -e "$app/embedded.mobileprovision" ]]; then
        echo "::error::The unsigned IPA must not contain an app signature or provisioning profile"
        exit 1
    fi

    ditto -c -k --norsrc --keepParent "$payload" "$output"
    unzip -tq "$output"
    unzip -Z1 "$output" | grep -Fx "Payload/TripApp.app/$executable"
}

if [[ "$mode" == validate ]]; then
    export_help="$(xcodebuild -help 2>&1)"
    for option in app-store-connect testFlightInternalTestingOnly authenticationKeyPath; do
        if [[ "$export_help" != *"$option"* ]]; then
            echo "::error::The runner Xcode does not advertise $option"
            exit 1
        fi
    done
    xcodebuild "${archive_args[@]}" CODE_SIGNING_ALLOWED=NO archive
    check_archive
    if [[ -n "${2:-}" ]]; then
        package_unsigned_ipa "$2"
    fi
    exit
fi

required=(
    IOS_BUNDLE_ID APPLE_TEAM_ID IOS_DISTRIBUTION_CERTIFICATE_BASE64 IOS_DISTRIBUTION_CERTIFICATE_PASSWORD
    IOS_PROVISIONING_PROFILE_BASE64 ASC_API_KEY_BASE64 ASC_API_KEY_ID ASC_API_ISSUER_ID
)
missing=0
for name in "${required[@]}"; do
    if [[ -z "${!name:-}" ]]; then
        echo "::error::Missing $name in the GitHub testflight environment"
        missing=1
    fi
done
if ((missing)); then exit 1; fi

decode() {
    local name="$1" path="$2"
    if ! printf '%s' "${!name}" | base64 -D > "$path" || [[ ! -s "$path" ]]; then
        echo "::error::$name must contain the Base64 value of the original file"
        exit 1
    fi
}
decode IOS_DISTRIBUTION_CERTIFICATE_BASE64 "$work_dir/distribution.p12"
decode IOS_PROVISIONING_PROFILE_BASE64 "$work_dir/distribution.mobileprovision"
decode ASC_API_KEY_BASE64 "$work_dir/AuthKey.p8"
security cms -D -i "$work_dir/distribution.mobileprovision" > "$work_dir/profile.plist"

profile_uuid="$(python3 - "$work_dir/profile.plist" <<'PY'
import datetime
import os
import plistlib
import sys
import uuid

with open(sys.argv[1], "rb") as stream:
    profile = plistlib.load(stream)

team = os.environ["APPLE_TEAM_ID"]
bundle_id = os.environ["IOS_BUNDLE_ID"]
entitlements = profile.get("Entitlements", {})
if team not in profile.get("TeamIdentifier", []):
    sys.exit("::error::The provisioning profile does not match APPLE_TEAM_ID")
prefixes = profile.get("ApplicationIdentifierPrefix", [team])
if entitlements.get("application-identifier") not in {f"{prefix}.{bundle_id}" for prefix in prefixes}:
    sys.exit("::error::The provisioning profile does not match IOS_BUNDLE_ID")
if profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices") or entitlements.get("get-task-allow"):
    sys.exit("::error::An App Store Connect distribution profile is required")
if profile["ExpirationDate"].replace(tzinfo=datetime.timezone.utc) <= datetime.datetime.now(datetime.timezone.utc):
    sys.exit("::error::The provisioning profile has expired")
uuid.UUID(profile["UUID"])
print(profile["UUID"])
PY
)"

keychain="$work_dir/signing.keychain-db"
keychain_password="$(openssl rand -hex 24)"
echo "::add-mask::$keychain_password"
security create-keychain -p "$keychain_password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$keychain_password" "$keychain"
security import "$work_dir/distribution.p12" -k "$keychain" -P "$IOS_DISTRIBUTION_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple: -s -k "$keychain_password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain"
if ! security find-identity -v -p codesigning "$keychain" | grep -q 'Apple Distribution'; then
    echo '::error::The PKCS#12 file must contain a valid Apple Distribution certificate and its private key'
    exit 1
fi
profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profile_dir"
installed_profile="$profile_dir/$profile_uuid.mobileprovision"
cp "$work_dir/distribution.mobileprovision" "$installed_profile"

build_number="$GITHUB_RUN_NUMBER.$GITHUB_RUN_ATTEMPT"
xcodebuild "${archive_args[@]}" \
    "CODE_SIGN_STYLE=Manual" "CODE_SIGN_IDENTITY=Apple Distribution" \
    "DEVELOPMENT_TEAM=$APPLE_TEAM_ID" "PROVISIONING_PROFILE_SPECIFIER=$profile_uuid" \
    "PRODUCT_BUNDLE_IDENTIFIER=$IOS_BUNDLE_ID" "CURRENT_PROJECT_VERSION=$build_number" archive
check_archive
codesign --verify --strict "$archive/Products/Applications/TripApp.app"

python3 - "$work_dir/ExportOptions.plist" "$profile_uuid" <<'PY'
import os
import plistlib
import sys

with open(sys.argv[1], "wb") as stream:
    plistlib.dump({
        "method": "app-store-connect",
        "destination": "upload",
        "teamID": os.environ["APPLE_TEAM_ID"],
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {os.environ["IOS_BUNDLE_ID"]: sys.argv[2]},
        "manageAppVersionAndBuildNumber": False,
        "testFlightInternalTestingOnly": True,
    }, stream)
PY
xcodebuild -exportArchive \
    -archivePath "$archive" \
    -exportPath "$work_dir/export" \
    -exportOptionsPlist "$work_dir/ExportOptions.plist" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$work_dir/AuthKey.p8" \
    -authenticationKeyID "$ASC_API_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_API_ISSUER_ID"
echo "Uploaded internal TestFlight build $build_number. Check App Store Connect after processing."
