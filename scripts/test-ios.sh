#!/usr/bin/env bash
# Compile and run XCTest on a fresh, disposable iPhone simulator, with no production credentials.
set -euo pipefail
if [[ "$(uname -s)" != Darwin ]] || ! command -v xcodebuild >/dev/null || ! command -v xcrun >/dev/null; then
  echo "Filmila iOS tests require macOS with Xcode and an installed iOS simulator runtime." >&2
  exit 2
fi
cd "$(dirname "$0")/.."
command -v python3 >/dev/null || { echo "python3 is required to select an installed simulator." >&2; exit 2; }
xcodebuild -version
output_dir="$(mktemp -d "${TMPDIR:-/tmp}/filmila-ios-qa.XXXXXX")"
echo "QA output: $output_dir"

# Reuse the runtime/device type only, never an existing simulator, account or keychain.
selection="$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
entries = json.load(sys.stdin)["devices"]
def version(runtime):
    return tuple(map(int, re.findall(r"\d+", runtime.split(".iOS-")[-1])))
for runtime in sorted((r for r in entries if ".iOS-" in r), key=version, reverse=True):
    for device in entries[runtime]:
        kind = device.get("deviceTypeIdentifier", "")
        if device.get("isAvailable", True) and kind.startswith("com.apple.CoreSimulator.SimDeviceType.iPhone"):
            print(runtime + " " + kind)
            sys.exit(0)
sys.exit("No available iPhone simulator runtime; install one in Xcode Settings > Platforms.")
')"
read -r runtime device_type <<< "$selection"
simulator="$(xcrun simctl create "Filmila-QA-$(date +%s)-$$" "$device_type" "$runtime")"
cleanup() {
  xcrun simctl shutdown "$simulator" >/dev/null 2>&1 || true
  xcrun simctl delete "$simulator" >/dev/null 2>&1 || true
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
xcrun simctl boot "$simulator"
xcrun simctl bootstatus "$simulator" -b

# Do not regenerate the checked-in project or resolve different package versions.
# Override the actual Info.plist substitutions and compile the isolated hosted-test UI.
# No signing profiles, real accounts, payments, APNs registration, or App Store deployment.
# Pass a Filmila-project-only setting; overriding SWIFT_ACTIVE_COMPILATION_CONDITIONS
# globally removes package-specific conditions (e.g. swift-crypto CRYPTO_IN_SWIFTPM).
xcodebuild \
  -project Filmila.xcodeproj \
  -scheme Filmila \
  -configuration Debug \
  -destination "platform=iOS Simulator,id=$simulator" \
  -derivedDataPath "$output_dir/DerivedData" \
  -resultBundlePath "$output_dir/FilmilaTests.xcresult" \
  -parallel-testing-enabled NO \
  -onlyUsePackageVersionsFromResolvedFile \
  CODE_SIGNING_ALLOWED=NO \
  'FILMILA_QA_SWIFT_CONDITION=FILMILA_ISOLATED_TEST_HOST' \
  'FILMILA_SUPABASE_URL=https://filmila-ci.invalid' \
  'FILMILA_API_BASE_URL=https://filmila-ci.invalid' \
  'FILMILA_SUPABASE_ANON_KEY=filmila-test-no-credentials' \
  test 2>&1 | tee "$output_dir/xcodebuild.log"

echo "XCTest succeeded. Result: $output_dir/FilmilaTests.xcresult"
