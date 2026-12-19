#!/bin/bash
# Click through the real app with made-up projects, and keep pictures. Only for a virtual machine with a screen.
# Build first: scripts/make-app.sh
set -uo pipefail
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This only runs inside a virtual machine."; exit 1; }
cd "$(dirname "$0")/.."
shots="$PWD/out/shots"; code="$HOME/Code"; mkdir -p "$shots"
cat > out/ui.applescript <<'A'
on run argv
  set {verb, wanted} to {item 1 of argv, item 2 of argv}
  set AppleScript's text item delimiters to " / "
  tell application "System Events" to tell process "StretchyPants"
    set found to ""
    set target to missing value
    set parts to entire contents of window 1
    repeat with i from 1 to count of parts
      set e to item i of parts
      set bits to {}
      set theRole to "unreadable"
      try
        set theRole to (value of attribute "AXRole" of e) as text
      on error why
        set end of bits to why
      end try
      repeat with label in {"AXTitle", "AXDescription", "AXValue", "AXIdentifier"}
        try
          set v to value of attribute (label as text) of e
          if v is not missing value then set end of bits to v as text
        end try
      end repeat
      set found to found & theRole & ": " & (bits as text) & linefeed
      if verb is "listheight" and theRole is "AXScrollArea" then return (item 2 of (get size of e)) as integer
      if verb is "press" and target is missing value and theRole is "AXButton" and bits contains wanted then set target to e
      if verb is "unfold" and theRole is "AXDisclosureTriangle" then set target to e
    end repeat
    if verb is "read" then return found
    if verb is "bottom" then return ((item 2 of (get position of window 1)) + (item 2 of (get size of window 1))) as integer
    if verb is "listheight" then return 0
    if target is missing value then error "no " & wanted & " in:" & linefeed & found
    perform action "AXPress" of target
  end tell
end run
A
cat > out/window-id.swift <<'S'
import CoreGraphics
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in all where w["kCGWindowLayer"] as? Int == 0 {
    if let owner = w["kCGWindowOwnerName"] as? String, ["Stretchy Pants", "StretchyPants"].contains(owner), let id = w["kCGWindowNumber"] { print(id); break }
}
S
swiftc -o out/window-id out/window-id.swift
ui() { osascript out/ui.applescript "$@"; }
stop() { echo "FAIL  $1"; ui read x; screencapture -x "$shots/failed.png"; exit 1; }
until_shows() {
  local text misses=0
  for _ in $(seq 1 120); do
    if text=$(ui read x 2>/dev/null); then misses=0; else misses=$((misses + 1)); fi
    grep -q "$1" <<<"$text" && return
    [ $misses -lt 20 ] || stop "can't read the window"
    sleep 0.5
  done
  stop "never showed: $1"
}
until_gone() { for _ in $(seq 1 60); do ui read x 2>/dev/null | grep -q "$1" || return 0; sleep 0.5; done; stop "still shows: $1"; }
snap() { screencapture -x -o -l "$(out/window-id)" "$shots/$1.png" || stop "no picture of $1"; }
print_of() { (cd "$1" && { find . -type f -exec shasum -a 256 {} +; find . -mindepth 1 -exec stat -f '%Sp %m %z %N' {} +; } | sort | shasum); }

bash scripts/dummy-data.sh
free=$(df -k "$HOME" | tail -1 | awk '{print int($4 * 1024 / 1e9)}')
out/stretchy setup --watch "$code" --to "/Volumes/Big Drive" --floor $((free + 1)) --target $((free + 2))
before=$(print_of "$code/space-llama")
open "out/Stretchy Pants.app"
until_shows "Could go to the drive"; snap 1-suggestions
tall=$(ui listheight x); [ "${tall:-0}" -ge 50 ] || stop "the list of projects is only ${tall:-0} points tall"; echo "PASS  The list can be seen"
ui press "Move space-llama" || stop "couldn't press Move"
until_shows "space-llama is on the drive"; snap 2-moved
[ ! -e "$code/space-llama" ] || stop "the original is still there"; echo "PASS  Move"
ui unfold x || stop "couldn't open the list"
until_shows "Bring back space-llama"; snap 3-on-the-drive
ui press "Bring back space-llama" || stop "couldn't press Bring back"
until_shows "space-llama is back where it was"; snap 4-back
[ "$(print_of "$code/space-llama")" = "$before" ] || stop "it came back different"; echo "PASS  Bring back, identical"

ui press "Keep haunted-toaster" || stop "couldn't press Keep"
until_gone "Keep haunted-toaster"; [ -d "$code/haunted-toaster" ] || stop "Keep lost the folder"
pkill -x StretchyPants; while pgrep -x StretchyPants >/dev/null; do sleep 0.2; done

# Far more projects than fit: the list has to stop growing and scroll.
for n in 1 2 3 4 5 6 7 8; do
  mkdir "$code/side-quest-$n"; head -c 60000000 /dev/urandom > "$code/side-quest-$n/data.bin"
  touch -t "$(date -v-"$((60 + n))"d +%Y%m%d%H%M)" "$code/side-quest-$n/data.bin"
done
open "out/Stretchy Pants.app"
until_shows "Move side-quest-1"; snap 5-long-list
ui read x | grep -q "Keep haunted-toaster" && stop "it offered a project I said to keep"; echo "PASS  Keep, and it's remembered"
ui read x | grep -q "Move space-llama" && stop "it offered a project I had just brought back"; echo "PASS  A project brought back stays"
tall=$(ui listheight x); bottom=$(ui bottom x); screen=$(osascript -e 'tell application "Finder" to get item 4 of (get bounds of window of desktop)')
[ "${tall:-0}" -ge 200 ] && [ "$tall" -le 250 ] || stop "the long list is ${tall:-0} points tall, not 200 to 250"
[ "${bottom:-99999}" -le "$screen" ] || stop "the window ends at $bottom on a screen $screen tall"
echo "PASS  A long list scrolls ($tall points) and the window stays on screen ($bottom of $screen)"
pkill -x StretchyPants
