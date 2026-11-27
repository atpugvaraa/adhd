#!/bin/sh
# Build adhd in Release and install it to ~/Applications, so it runs without Xcode.
#
# Uses the project-local GhosttyKit setup unchanged (see README and
# scripts/link-ghostty.sh). Build products go to build/ (ignored by Git).
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
derived_data="$project_root/build"
built_app="$derived_data/Build/Products/Release/adhd.app"
install_dir="$HOME/Applications"
installed_app="$install_dir/adhd.app"
bundle_id="aaravgupta.adhd"

if [ ! -e "$project_root/GhosttyKit.xcframework" ]; then
  echo "GhosttyKit.xcframework is missing. Set it up first: ./scripts/link-ghostty.sh" >&2
  exit 1
fi

echo "Building adhd (Release)..."
log="$derived_data/install-build.log"
mkdir -p "$derived_data"
if ! xcodebuild \
  -project "$project_root/adhd.xcodeproj" \
  -scheme adhd \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$derived_data" \
  build >"$log" 2>&1; then
  echo "Build FAILED. Errors:" >&2
  grep -E "error:" "$log" | head -20 >&2 || true
  echo "Full log: $log" >&2
  exit 1
fi

if [ ! -d "$built_app" ]; then
  echo "Build succeeded but $built_app was not produced." >&2
  exit 1
fi

# Quit a running adhd. A quit request with the Workspace open only closes the
# Workspace (that is the app's Cmd-Q behavior), so ask up to three times, then
# fall back to SIGTERM.
if pgrep -x adhd >/dev/null 2>&1; then
  echo "Quitting the running adhd..."
  for _ in 1 2 3; do
    osascript -e "tell application id \"$bundle_id\" to quit" >/dev/null 2>&1 || true
    sleep 1
    pgrep -x adhd >/dev/null 2>&1 || break
  done
  if pgrep -x adhd >/dev/null 2>&1; then
    pkill -TERM -x adhd || true
    sleep 1
  fi
  if pgrep -x adhd >/dev/null 2>&1; then
    echo "adhd is still running (is it attached to the Xcode debugger?). Stop it and run this again." >&2
    exit 1
  fi
fi

echo "Installing to $installed_app..."
mkdir -p "$install_dir"
rm -rf "$installed_app"
ditto "$built_app" "$installed_app"

echo "Launching..."
open "$installed_app"
echo "Done: adhd installed and launched from $installed_app"
