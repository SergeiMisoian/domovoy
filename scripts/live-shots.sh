#!/bin/bash
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
name=${1:?Pass a presentation name}
delay=${2:-0}
[[ $name =~ ^[a-zA-Z0-9_-]+$ && $delay =~ ^[0-9]+([.][0-9]+)?$ ]] || exit 2
case "$name" in
  dormant|ears|nod) size=360,54 ;;
  capsule) size=360,96 ;;
  alert*|toast*|digest*|peek*) size=580,340 ;;
  panel*|card*) size=660,740 ;;
  *) exit 2 ;;
esac
region=$(osascript -l JavaScript -e '
  ObjC.import("AppKit")
  ObjC.import("CoreGraphics")
  ObjC.bindFunction("CGPreflightScreenCaptureAccess", ["bool", []])
  function run(argv) {
    if (!$.CGPreflightScreenCaptureAccess()) throw Error("Screen capture unavailable")
    const screens = $.NSScreen.screens
    const base = screens.firstObject.frame
    let screen = $.NSScreen.mainScreen
    for (let i=0; i<screens.count; i++) {
      const candidate = screens.objectAtIndex(i)
      if (candidate.safeAreaInsets.top > 0) { screen = candidate; break }
    }
    const f = screen.frame, [w,h] = argv[0].split(",").map(Number)
    return [Math.floor(f.origin.x+(f.size.width-w)/2),Math.floor(base.size.height-f.origin.y-f.size.height),w,h].join(",")
  }' "$size")
mkdir -p .build/acceptance/shots
file=".build/acceptance/shots/$name-$(date +%Y%m%d-%H%M%S)-$$.png"
sleep "$delay"
screencapture -x -R"$region" "$file"
echo "$file"
