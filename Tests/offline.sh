#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -f "$dir/offline" "$dir/ref.o" "$dir/reference"; rmdir "$dir"' EXIT
clang++ -std=c++17 -O2 -Wall -Wextra -Werror -IAudioDSP/src Tests/Offline.cpp -o "$dir/offline"
"$dir/offline"
