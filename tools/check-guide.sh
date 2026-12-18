#!/usr/bin/env bash
# Builds and runs the code in the customer install guide exactly as it is written, the way a customer does: the
# guide's vcpkg-configuration.json (vcpkg and this registry from GitHub, at the guide's baselines), vcpkg.json,
# CMakeLists.txt and main.cpp, and the build command from the guide.
#
#   tools/check-guide.sh <guide.md> <scratch dir>
#
# A code block is built when the line before it is <!-- example: <dir>/<file> [<dir>/<file> ...] -->; the block is
# written to each file named. Each <dir> is one project; it is built once per standard in CXX_STANDARDS (default
# "17 20") and its my_app is run. The guide's placeholder SDK key is not a real key, so the SDK is refused and every
# evaluation answers its default: the run checks that the program works end to end, not flag values.
set -euo pipefail

guide="$(cd "$(dirname "${1:?guide}")" && pwd)/$(basename "$1")"
scratch="${2:?scratch dir}"
: "${VCPKG_ROOT:?set VCPKG_ROOT}"
CXX_STANDARDS="${CXX_STANDARDS:-17 20}"
RUN_TIMEOUT="${RUN_TIMEOUT:-120}"

rm -rf "$scratch"
mkdir -p "$scratch/src"

awk -v out="$scratch/src" '
    /^<!-- example: .* -->$/ { n = split(substr($0, 15, length($0) - 18), targets, " "); pending = 1; next }
    pending && !inblock && /^```/ { inblock = 1; next }
    inblock && /^```/ { inblock = 0; pending = 0; next }
    inblock {
        for (i = 1; i <= n; i++) {
            file = out "/" targets[i]
            dir = file; sub(/\/[^\/]*$/, "", dir)
            system("mkdir -p \"" dir "\"")
            print > file
        }
    }
' "$guide"

projects=()
for dir in "$scratch"/src/*/; do
    projects+=("$(basename "$dir")")
done
[[ ${#projects[@]} -gt 0 ]] || { echo "error: no example blocks found in $guide" >&2; exit 1; }

for project in "${projects[@]}"; do
    src="$scratch/src/$project"
    for file in vcpkg-configuration.json vcpkg.json CMakeLists.txt main.cpp; do
        [[ -s "$src/$file" ]] || { echo "error: the guide has no $project/$file block" >&2; exit 1; }
    done
    printf '\n=== %s: files taken from the guide\n' "$project"
    for file in "$src"/*; do
        printf -- '--- %s\n' "$(basename "$file")"
        cat "$file"
    done
done

for project in "${projects[@]}"; do
    src="$scratch/src/$project"
    for standard in $CXX_STANDARDS; do
        printf '\n=== %s, C++%s\n' "$project" "$standard"
        build="$scratch/build/$project-cxx$standard"
        # The guide's build command, plus the standard under test and a build dir per standard.
        cmake -S "$src" -B "$build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_STANDARD="$standard" \
            -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
        cmake --build "$build" -j "$(nproc)"

        echo "--- running my_app"
        status=0
        timeout "$RUN_TIMEOUT" "$build/my_app" || status=$?
        [[ $status -eq 0 ]] || { echo "error: $project my_app (C++$standard) exited with $status" >&2; exit 1; }
        echo "$project my_app (C++$standard) exited with 0"
    done
done

printf '\nEvery example in the guide built and ran: %s (C++ %s).\n' "${projects[*]}" "$CXX_STANDARDS"
