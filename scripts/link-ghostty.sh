#!/bin/sh
set -eu

project_root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
checkout="$project_root/references/ghostty"
framework="$checkout/macos/GhosttyKit.xcframework"
resources="$checkout/zig-out/share/ghostty"
terminfo="$checkout/zig-out/share/terminfo"
framework_link="$project_root/GhosttyKit.xcframework"
framework_target="references/ghostty/macos/GhosttyKit.xcframework"

if [ ! -d "$checkout/.git" ]; then
  echo "Ghostty source checkout not found at: $checkout" >&2
  echo "From the project root, run:" >&2
  echo "  git clone https://github.com/ghostty-org/ghostty.git references/ghostty" >&2
  exit 1
fi

echo "Building GhosttyKit using the upstream Zig build..."
(cd "$checkout" && zig build -Doptimize=ReleaseFast -Demit-macos-app=false)

static_library="$framework/macos-arm64_x86_64/ghostty-internal.a"
for required in "$framework/Info.plist" "$static_library" "$resources" "$terminfo"; do
  if [ ! -e "$required" ]; then
    echo "Ghostty build is incomplete: missing $required" >&2
    exit 1
  fi
done

if ! lipo -archs "$static_library" | tr ' ' '\n' | grep -qx arm64; then
  echo "GhosttyKit must contain a macOS arm64 slice: $static_library" >&2
  exit 1
fi

if [ -L "$framework_link" ]; then
  existing=$(readlink "$framework_link")
  if [ "$existing" != "$framework_target" ]; then
    echo "Refusing to replace existing symlink: $framework_link -> $existing" >&2
    exit 1
  fi
elif [ -e "$framework_link" ]; then
  echo "Refusing to replace existing path: $framework_link" >&2
  exit 1
else
  ln -s "$framework_target" "$framework_link"
fi

echo "GhosttyKit and runtime resources are ready inside: $project_root"
