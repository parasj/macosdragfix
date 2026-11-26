#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# The signed release executable is separately smoke-tested. Stub its two
# management operations here so installer tests can never approve the real Mac.
export HOME="$tmp/User With Spaces"
mkdir -p "$HOME" "$tmp/package" "$tmp/tools"
cp "$root/dragfixctl" "$root/it.m6i.macosdragfix.plist" "$tmp/package/"
cat > "$tmp/package/macosdragfix" <<'STUB'
#!/bin/bash
case "$1" in
  --enable) echo test-build > "$HOME/Library/Application Support/macosdragfix/enabled-build" ;;
  --status) echo "test status" ;;
  --probe) echo "probe only" ;;
  *) exit 2 ;;
esac
STUB
cat > "$tmp/tools/launchctl" <<'STUB'
#!/bin/bash
case "$1" in
  print) [[ -f "$HOME/loaded" ]] && echo "state = ${TEST_AGENT_STATE:-running}" ;;
  bootstrap) test -f "$3" && touch "$HOME/loaded" ;;
  kickstart) test -f "$HOME/loaded" ;;
  bootout) rm "$HOME/loaded" ;;
  *) exit 2 ;;
esac
STUB
printf '#!/bin/bash\nexit 0\n' > "$tmp/tools/codesign"
chmod +x "$tmp/package/macosdragfix" "$tmp/tools/"*
export PATH="$tmp/tools:$PATH"
ctl="$tmp/package/dragfixctl"
dir="$HOME/Library/Application Support/macosdragfix"
plist="$HOME/Library/LaunchAgents/it.m6i.macosdragfix.plist"
"$ctl" install
[[ "$(plutil -extract ProgramArguments raw "$plist")" == 1 ]]
[[ "$(plutil -extract ProgramArguments.0 raw "$plist")" == "$dir/macosdragfix" ]]
[[ "$(plutil -extract StandardErrorPath raw "$plist")" == "$HOME/Library/Logs/macosdragfix.log" ]]
[[ "$(plutil -extract RunAtLoad raw "$plist")" == true ]]
! plutil -extract KeepAlive raw "$plist" >/dev/null 2>&1 || exit 1
"$ctl" install
"$dir/dragfixctl" disable
[[ ! -e "$HOME/loaded" && ! -e "$dir/enabled-build" ]]
"$dir/dragfixctl" enable
[[ -f "$HOME/loaded" && -s "$dir/enabled-build" ]]
"$dir/dragfixctl" status | grep -q "Login agent: running"
TEST_AGENT_STATE="not running" "$dir/dragfixctl" status | grep -qx "Login agent: not running"
"$dir/dragfixctl" disable
[[ "$("$dir/dragfixctl" probe)" == "probe only" && ! -e "$dir/enabled-build" && ! -e "$HOME/loaded" ]]
touch "$HOME/.macosdragfix.yml"
"$dir/dragfixctl" uninstall
"$ctl" uninstall
[[ ! -e "$dir/macosdragfix" && ! -e "$plist" && -f "$HOME/.macosdragfix.yml" ]]
echo "Passed install, reinstall, status, disable, enable and uninstall in an isolated home."
