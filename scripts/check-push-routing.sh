#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{
  echo "import Foundation"
  sed -n '/^private enum PushFailure/,/^private struct PushIdentity/{ /^private struct PushIdentity/!p; }' Filmila/App/PushNotifications.swift
  cat <<'SWIFT'
let file = URL(fileURLWithPath: CommandLine.arguments[1])
for (value, expected) in [("development", "sandbox"), ("production", "production"), ("unexpected", nil)] {
    let data = try PropertyListSerialization.data(fromPropertyList: ["Entitlements": ["aps-environment": value, "com.apple.developer.team-identifier": "ZD8RM2PXDL", "application-identifier": "ZD8RM2PXDL.com.filmila.app"]], format: .xml, options: 0)
    try (Data([0,1]) + data + Data([255])).write(to: file)
    precondition((try? PushRouting.environment(profile: file, hasReceipt: true)) == expected)
}
for (team, app) in [("wrong", "com.filmila.app"), ("ZD8RM2PXDL", "com.filmila.other")] {
    let rights = ["aps-environment": "development", "com.apple.developer.team-identifier": team, "application-identifier": team + "." + app]
    try PropertyListSerialization.data(fromPropertyList: ["Entitlements":rights], format:.xml, options:0).write(to:file)
    precondition((try? PushRouting.environment(profile:file, hasReceipt:true)) == nil)
}
precondition((try? PushRouting.environment(profile: nil, hasReceipt: true)) == "production")
precondition((try? PushRouting.environment(profile: nil, hasReceipt: false)) == nil)
precondition(PushRouting.filmID(["film_id":"42"]) == 42)
for bad in ["0", "-1", "filmila://payment", "99999999999999999999999999"] {
    precondition(PushRouting.filmID(["film_id":bad]) == nil)
}
print("12 push routing checks passed")
SWIFT
} > "$dir/main.swift"
swift -module-cache-path "$dir/modules" "$dir/main.swift" "$dir/profile"
