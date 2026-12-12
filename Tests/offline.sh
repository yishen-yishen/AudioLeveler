#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -f "$dir/live" "$dir/offline" "$dir/ref.o" "$dir/reference"; rmdir "$dir"' EXIT
clang++ -std=c++17 -O2 -Wall -Wextra -Werror -IAudioDSP/src Tests/Offline.cpp AudioDSP/src/Realtime.cpp -o "$dir/offline"
"$dir/offline"
clang++ -std=c++17 -O2 -Wall -Wextra -Werror -IAudioDSP/include Tests/LiveUpdates.cpp AudioDSP/src/Realtime.cpp -o "$dir/live"
"$dir/live"
if [ -n "${EBUR128_SRC:-}" ]; then
    clang -O2 -c "$EBUR128_SRC/ebur128.c" -o "$dir/ref.o"
    clang++ -std=c++17 -O2 -IAudioDSP/src -I"$EBUR128_SRC" Tests/Reference.cpp "$dir/ref.o" -o "$dir/reference"
    "$dir/reference"
fi
