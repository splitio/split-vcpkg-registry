#!/usr/bin/env bash
# Installs the ports the way a customer does (manifest mode, this registry next to the vcpkg default registry) and
# builds and runs a consumer: the client-side product alone, the server-side product alone, both together, and the
# OpenFeature provider (which brings the client-side product and the OpenFeature SDK).
#
#   tools/test-install.sh <registry dir> <registry commit> <cpp-client checkout at the release> <scratch dir>
#
# The consumer sources are the cpp-client test_package consumers at the release, so they match its API. Each consumer
# prints the versions it linked, which must be the release versions; the OpenFeature consumer is this registry's own
# (tests/consumer/openfeature) and prints the client-side versions it linked through the provider. VCPKG_ROOT is the default registry (builtin, at
# its checked-out commit); CXX_STANDARD defaults to 20 (the device target).
set -euo pipefail

registry="$(cd "${1:?registry dir}" && pwd)"
baseline="${2:?registry commit}"
source_dir="$(cd "${3:?cpp-client checkout}" && pwd)"
scratch="${4:?scratch dir}"
: "${VCPKG_ROOT:?set VCPKG_ROOT}"
CXX_STANDARD="${CXX_STANDARD:-20}"
tests="$(cd "$(dirname "${BASH_SOURCE[0]}")/../tests/consumer" && pwd)"
default_baseline="$(git -C "$VCPKG_ROOT" rev-parse HEAD)"

commons_version="$(cat "$source_dir/versions/commons")"
declare -A product_version=(
    [client_side]="$(cat "$source_dir/versions/client_side")"
    [server_side]="$(cat "$source_dir/versions/server_side")"
)

for scenario in client_side server_side both openfeature; do
    printf '\n--- %s\n' "$scenario"
    dir="$scratch/$scenario"
    rm -rf "$dir"
    mkdir -p "$dir"
    cp "$tests/$scenario"/* "$dir/"
    for product in client_side server_side; do
        cp "$source_dir/packaging/conan/$product/test_package/consumer.cpp" "$dir/$product.cpp"
    done
    cat >"$dir/vcpkg-configuration.json" <<EOF
{
  "default-registry": { "kind": "builtin", "baseline": "$default_baseline" },
  "registries": [
    {
      "kind": "git",
      "repository": "$registry",
      "baseline": "$baseline",
      "packages": [ "split-commons", "split-client-side", "split-server-side", "openfeature-cpp-sdk", "split-openfeature-client" ]
    }
  ]
}
EOF
    cmake -S "$dir" -B "$dir/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DCMAKE_CXX_STANDARD="$CXX_STANDARD" \
        -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
    cmake --build "$dir/build"

    for binary in client_side server_side openfeature; do
        [[ -x "$dir/build/$binary" ]] || continue
        product="$binary"
        [[ "$binary" == openfeature ]] && product=client_side
        output="$("$dir/build/$binary")"
        echo "$binary: $output"
        expected="${product_version[$product]}"
        grep -qF -- "$expected" <<<"${output%% on *}" || { echo "error: $product linked ${output%% on *}, expected $expected" >&2; exit 1; }
        grep -qF -- "$commons_version" <<<"${output##* on }" || { echo "error: $product linked commons ${output##* on }, expected $commons_version" >&2; exit 1; }
    done
done
printf '\nAll consumers built and ran against the release.\n'
