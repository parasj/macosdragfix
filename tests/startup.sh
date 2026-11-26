#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp" CFFIXED_USER_HOME="$tmp"
dir="$tmp/Library/Application Support/macosdragfix"
mkdir -p "$dir"
bin="$root/build/macosdragfix"
echo previous-test-build > "$dir/enabled-build"
status="$("$bin" --status)"
[[ "$status" == *"Approved build: previous-test-build"* && "$status" == *"Workaround: disabled"* ]]
message="$("$bin" 2>&1)"
[[ "$message" == *"disabled for macOS build"* && ! -e "$tmp/.macosdragfix.yml" && ! -e "$dir/instance.lock" ]]
"$bin" --enable
[[ "$(cat "$dir/enabled-build")" == "$(sw_vers -buildVersion)" ]]
[[ "$("$bin" --status)" == *"Workaround: enabled for this build"* ]]
echo "Passed signed executable startup on an outdated approval and explicit re-enable."
