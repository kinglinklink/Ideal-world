#!/usr/bin/env bash
# Builds the native sim kernel (native/) for Linux and Windows x86_64.
#     tools/build_native.sh            # both
#     tools/build_native.sh linux      # one
# Needs: python3 with scons (pip install scons), g++, and for Windows the
# MinGW cross-compiler (Ubuntu: apt-get install g++-mingw-w64-x86-64-posix).
# Then let Godot find the extension once: godot --headless --path . --import
set -euo pipefail
cd "$(dirname "$0")/../native"
GODOT_CPP_COMMIT=7d69bf2   # godot-cpp master, Dec 2026; built with api_version=4.6
if [ ! -d godot-cpp ]; then
	git clone -q https://github.com/godotengine/godot-cpp.git godot-cpp
fi
git -C godot-cpp fetch -q --depth 50 origin master 2>/dev/null || true
git -C godot-cpp checkout -q "$GODOT_CPP_COMMIT"
platforms=("$@")
if [ ${#platforms[@]} -eq 0 ]; then
	platforms=(linux windows)
fi
jobs=${NATIVE_JOBS:-$(nproc 2>/dev/null || echo 2)}
for platform in "${platforms[@]}"; do
	# godot-cpp leaves object files beside the sources for every platform, so
	# clear them between platforms or one links the other's.
	find src godot-cpp/src godot-cpp/gen -name '*.os' -delete 2>/dev/null || true
	extra=()
	if [ "$platform" = windows ]; then
		extra=(use_mingw=yes)
	fi
	scons platform="$platform" target=template_release build_profile=build_profile.json -j"$jobs" "${extra[@]}"
done
find src godot-cpp/src godot-cpp/gen -name '*.os' -delete 2>/dev/null || true
ls -la bin
