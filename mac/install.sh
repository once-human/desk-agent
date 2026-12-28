#!/bin/zsh
# desk-agent installer for macOS. ../install.sh runs this on a Mac. Safe to run again.
#
#   ./install.sh                 build and install the agent, its background service, the app,
#                                the Claude Code hooks and the browser bridge
#   ./install.sh --no-hooks | --no-browser | --no-service | --no-gui
#   ./install.sh --uninstall     remove everything it installed (keeps your config and key)
#   ./install.sh --uninstall --purge   also delete config, key, queue and state
set -euo pipefail
cd "${0:a:h}/.."
BIN=$HOME/.local/bin/desk-agent
CONFIG=${XDG_CONFIG_HOME:-$HOME/.config}/desk-agent
STATE=${XDG_STATE_HOME:-$HOME/.local/state}/desk-agent
LABEL=in.onkaryaglewad.desk-agent
PLIST=$HOME/Library/LaunchAgents/$LABEL.plist
APP="$HOME/Applications/Desk Agent.app"
HOOKS=1 BROWSER=1 SERVICE=1 GUI=1 UNINSTALL=0 PURGE=0
for a in "$@"; do case $a in
  --no-hooks) HOOKS=0 ;; --no-browser) BROWSER=0 ;; --no-service) SERVICE=0 ;; --no-gui) GUI=0 ;;
  --uninstall) UNINSTALL=1 ;; --purge) PURGE=1 ;;
  *) sed -n '2,9p' mac/install.sh | sed 's/^# \{0,1\}//'; [[ $a == -h || $a == --help ]] && exit 0 || exit 2 ;;
esac; done
say() { print -P "%B==>%b $*" }

stop_service() {
  launchctl bootout gui/$UID/$LABEL 2>/dev/null || return 0
  for i in {1..40}; do launchctl print gui/$UID/$LABEL >/dev/null 2>&1 || return 0; sleep 0.25; done
}

if (( UNINSTALL )); then
  say "Uninstalling desk-agent"
  stop_service
  [[ -x $BIN ]] && { "$BIN" uninstall-hooks || true; "$BIN" uninstall-native-host || true; }
  rm -f "$PLIST" "$BIN"
  rm -rf "$HOME/Applications/Desk Agent.app"
  if (( PURGE )); then rm -rf "${CONFIG:?}" "${STATE:?}"; else echo "Kept $CONFIG and $STATE. Use --purge to delete them."; fi
  exit 0
fi

command -v go >/dev/null || { echo "Go is needed to build desk-agent: brew install go" >&2; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "Xcode's command line tools are needed: xcode-select --install" >&2; exit 1; }
VERSION=$(git describe --tags --always --dirty 2>/dev/null || echo dev)
# Your own certificate if you have one, so macOS sees the same program after a rebuild.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}'); ID=${ID:--}

say "Building desk-agent $VERSION"
mkdir -p "${BIN:h}"
go build -trimpath -ldflags "-s -w -X main.version=$VERSION" -o "$BIN.new" .
codesign --force -s "$ID" -i $LABEL "$BIN.new" 2>/dev/null
mv -f "$BIN.new" "$BIN"
"$BIN" init
mkdir -p "$STATE/run/safari"; chmod 700 "$STATE" "$STATE/run" "$STATE/run/safari"

if (( GUI )); then
  say "Desk Agent app"
  OUT=bin/mac; A="$OUT/Desk Agent.app"; X="$A/Contents/PlugIns/Desk Agent Safari.appex"
  rm -rf "$OUT"; mkdir -p "$A/Contents/"{MacOS,Resources} "$X/Contents/"{MacOS,Resources}
  T=arm64-apple-macos15.0; [[ $(uname -m) == x86_64 ]] && T=x86_64-apple-macos15.0
  xcrun swiftc -O -parse-as-library -target $T mac/App/*.swift -o "$A/Contents/MacOS/Desk Agent" &
  P1=$!
  xcrun swiftc -O -parse-as-library -application-extension -module-name DeskAgentSafari -target $T mac/Safari/*.swift \
    -Xlinker -e -Xlinker _NSExtensionMain -o "$X/Contents/MacOS/Desk Agent Safari" &
  P2=$!
  xcrun swift mac/icon.swift gui/data/in.onkaryaglewad.DeskAgent.svg "$OUT/icon.png"
  S="$OUT/DeskAgent.iconset"; mkdir "$S"
  for n in 16 32 128 256 512; do
    sips -z $n $n "$OUT/icon.png" --out "$S/icon_${n}x$n.png" >/dev/null
    sips -z $((n*2)) $((n*2)) "$OUT/icon.png" --out "$S/icon_${n}x$n@2x.png" >/dev/null
  done
  iconutil -c icns "$S" -o "$A/Contents/Resources/DeskAgent.icns"
  cp extension/background.js extension/icon.png "$X/Contents/Resources/"
  cp extension/manifest.safari.json "$X/Contents/Resources/manifest.json"
  info() { # file, name, id, type
    plutil -create xml1 "$1"
    for kv in "CFBundleName=$2" "CFBundleDisplayName=$2" "CFBundleExecutable=$2" "CFBundleIdentifier=$3" "CFBundlePackageType=$4" \
      "CFBundleShortVersionString=1.0" "CFBundleVersion=1" "LSMinimumSystemVersion=15.0" "CFBundleInfoDictionaryVersion=6.0"; do
      plutil -insert "${kv%%=*}" -string "${kv#*=}" "$1"; done
  }
  info "$A/Contents/Info.plist" "Desk Agent" in.onkaryaglewad.DeskAgent APPL
  plutil -insert CFBundleIconFile -string DeskAgent "$A/Contents/Info.plist"
  info "$X/Contents/Info.plist" "Desk Agent Safari" in.onkaryaglewad.DeskAgent.Safari 'XPC!'
  plutil -replace CFBundleDisplayName -string "Desk Agent" "$X/Contents/Info.plist"
  plutil -insert NSExtension -json '{"NSExtensionPointIdentifier":"com.apple.Safari.web-extension","NSExtensionPrincipalClass":"Handler"}' "$X/Contents/Info.plist"
  wait $P1; wait $P2
  codesign --force -s "$ID" --entitlements mac/Safari/entitlements.plist "$X" 2>/dev/null
  codesign --force -s "$ID" "$A" 2>/dev/null
  mkdir -p ~/Applications; rm -rf "$HOME/Applications/Desk Agent.app"; ditto "$A" "$APP"
  # Only the installed copy should offer its extension to Safari.
  rm -rf "$OUT"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
fi

if (( SERVICE )); then
  say "Background service"
  mkdir -p "${PLIST:h}"
  stop_service
  sed -e "s|@BINARY@|$BIN|" -e "s|@STATE@|$STATE|" mac/$LABEL.plist > "$PLIST"
  launchctl bootstrap gui/$UID "$PLIST"
fi
if (( HOOKS )); then say "Claude Code hooks (your own hooks are kept)"; "$BIN" install-hooks --binary "$BIN" || true; fi
if (( BROWSER )); then
  say "Browser bridge"; "$BIN" install-native-host --binary "$BIN" || true
  extension/build.sh
fi
sleep 1
"$BIN" doctor || true
[[ -s $CONFIG/key ]] || echo "\nNext: open Desk Agent, choose Health and paste your site key."
