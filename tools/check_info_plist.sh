#!/bin/sh
# Fails when MoodifyiOS/Info.plist would break the app on real devices.
set -u
PLIST="${1:-MoodifyiOS/Info.plist}"
fail=0

has() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" >/dev/null 2>&1; }

if has UISupportedDevices; then
  echo "error: remove UISupportedDevices from $PLIST. It takes model codes (iPhone14,3), so family names match no device and installs fail with DeviceNotSupportedByThinning. Device families come from TARGETED_DEVICE_FAMILY."
  fail=1
fi

if ! has UILaunchScreen && ! has UILaunchStoryboardName; then
  echo "error: add a UILaunchScreen dictionary to $PLIST. Without a launch screen iOS runs the app in a letterboxed legacy screen size on devices (black bars, oversized and truncated text)."
  fail=1
fi

[ "$fail" -eq 0 ] && echo "Info.plist device checks passed."
exit "$fail"
