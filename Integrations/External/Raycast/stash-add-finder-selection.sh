#!/bin/bash
# Raycast Script Command: show the files selected in Finder in a Stash shelf.
# Install: Raycast → Settings → Extensions → Script Commands → Add Directory (this folder).
#
# @raycast.schemaVersion 1
# @raycast.title Add Finder Selection to Stash
# @raycast.mode silent
# @raycast.icon 📥
# @raycast.packageName Stash
set -euo pipefail
selection=$(osascript -e 'tell application "Finder" to set s to selection as alias list' \
  -e 'set out to ""' -e 'repeat with f in s' -e 'set out to out & POSIX path of f & linefeed' -e 'end repeat' -e 'return out')
if [ -z "$selection" ]; then echo "Nothing selected in Finder"; exit 0; fi
args=()
while IFS= read -r line; do [ -n "$line" ] && args+=("$line"); done <<< "$selection"
open -a Stash -- "${args[@]}"
echo "Added ${#args[@]} item(s) to Stash"
