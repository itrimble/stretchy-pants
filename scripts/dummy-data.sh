#!/bin/bash
# Fill a TEST virtual machine with made-up projects and a pretend external drive.
# Refuses to run on a real Mac.
set -euo pipefail
[ "$(sysctl -n kern.hv_vmm_present)" = 1 ] || { echo "This only runs inside a virtual machine."; exit 1; }
code="$HOME/Code"; [ ! -e "$code" ] || { echo "$code already exists."; exit 1; }
mkdir -p "$code"
project() { # name, MB, days old
  mkdir -p "$code/$1/Sources" "$code/$1/Assets"
  echo "print(\"$1\")" > "$code/$1/Sources/main.swift"
  head -c "$(($2 * 1000000))" /dev/urandom > "$code/$1/Assets/textures.bin"
  find "$code/$1" -type f -exec touch -t "$(date -v-"$3"d +%Y%m%d%H%M)" {} +
}
project space-llama 700 200
project recipe-robot 450 120
project haunted-toaster 300 75
project todo-app-number-9 250 45
project banana-phone 350 3          # still being worked on
project secret-santa 120 150        # has a pretend key in it
echo "API_KEY=pretend" > "$code/secret-santa/.env"; touch -t "$(date -v-150d +%Y%m%d%H%M)" "$code/secret-santa/.env"
hdiutil create -size 6g -fs APFS -volname "Big Drive" -type SPARSE "$HOME/big-drive" >/dev/null
hdiutil attach "$HOME/big-drive.sparseimage" >/dev/null
du -sh "$code"/*; df -h / "/Volumes/Big Drive"
