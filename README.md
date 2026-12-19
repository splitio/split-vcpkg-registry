# Harness FME (Split) vcpkg registry

A [vcpkg](https://vcpkg.io) git registry for the Harness FME (Split) C++ SDK:

| Port | What it is |
|---|---|
| `split-client-side` | The client-side SDK: a client is bound to its key (devices, desktop and embedded apps). |
| `split-server-side` | The server-side SDK: any key is evaluated and passed on every call (services). |
| `split-commons` | The core both products share. You don't need to list it; the products depend on it. |
| `split-openfeature-client` | The [OpenFeature](https://openfeature.dev) provider for the client-side SDK. |
| `openfeature-cpp-sdk` | The OpenFeature C++ SDK, which the provider needs. You don't need to list it; the provider depends on it. |

The SDK sources are at [github.com/splitio/cpp-client](https://github.com/splitio/cpp-client), and the provider's at [github.com/splitio/split-openfeature-provider-cpp-client](https://github.com/splitio/split-openfeature-provider-cpp-client). The SDK is in beta.

## Using the SDK

Add this registry next to the default one in your project's `vcpkg-configuration.json`. Set `baseline` to a commit of this repository; moving the baseline is how you pick up new releases.

```json
{
  "default-registry": {
    "kind": "git",
    "repository": "https://github.com/microsoft/vcpkg",
    "baseline": "<a microsoft/vcpkg commit, e.g. the one of tag 2026.10.16>"
  },
  "registries": [
    {
      "kind": "git",
      "repository": "https://github.com/splitio/split-vcpkg-registry",
      "baseline": "<a commit of this repository>",
      "packages": [ "split-commons", "split-client-side", "split-server-side", "openfeature-cpp-sdk", "split-openfeature-client" ]
    }
  ]
}
```

Then depend on the product you use in `vcpkg.json`:

```json
{
  "dependencies": [ "split-client-side" ]
}
```

and link it from CMake:

```cmake
find_package(split-client-side CONFIG REQUIRED)
target_link_libraries(app PRIVATE split::client_side)
```

For the server-side SDK, use `split-server-side` and `split::server_side`. The SDK needs C++17 or later.

### Using the OpenFeature provider

Depend on `split-openfeature-client`; it brings the client-side SDK and the OpenFeature SDK with it:

```json
{
  "dependencies": [ "split-openfeature-client" ]
}
```

```cmake
find_package(split-openfeature-client CONFIG REQUIRED)
target_link_libraries(app PRIVATE split::openfeature_client)
```

The provider and the OpenFeature SDK are built against the Abseil your vcpkg baseline has; the provider's own pin to Abseil 20250814 doesn't apply here, so you don't need an Abseil override. Both are static libraries.

The full step-by-step guide, with complete examples for the provider and the SDK, is [docs/install-guide.md](docs/install-guide.md). The Harness pipeline `split_vcpkg_registry_check_guide` builds and runs its code exactly as written, from GitHub, the way a customer does ([tools/check-guide.sh](tools/check-guide.sh)).

## How releases get here

Nobody edits the SDK ports (`split-commons`, `split-client-side`, `split-server-side`) or their versions by hand. The Harness pipeline `split_vcpkg_registry_release_cpp_client` (Harness_Split) does it:

1. A `split-<commons|client-side|server-side>-v<x.y.z>` tag pushed to cpp-client starts it. It can also be run by hand with a tag.
2. It releases every release tag on that commit together. It generates each port from the in-repo port at `packaging/vcpkg/ports/<port>` in cpp-client at the tag ([tools/update_ports.py](tools/update_ports.py)). The registry port downloads the release from GitHub, pinned to the commit and its SHA512, and uses the public homepage.
3. It records the versions (`vcpkg x-add-version`). It then installs the client-side product, the server-side product, both, and the OpenFeature provider, from the new registry commit, and builds and runs a consumer for each ([tools/test-install.sh](tools/test-install.sh)).
4. It pushes `release/cpp-client-<commit>-pv<port-version>` and opens a pull request. Merging the pull request publishes the release; the registry is then synced to GitHub.

The tags of one release start one run each. The first run opens the pull request; the others find its branch and stop. A port is regenerated only when the registry doesn't have that version yet. Published versions are never rewritten.

The pipeline waits up to 30 minutes for the release commit to appear on github.com/splitio/cpp-client. If cpp-client hasn't been synced to GitHub by then, the run fails; sync it and run the pipeline again.

### The OpenFeature ports

`split-openfeature-client` and `openfeature-cpp-sdk` are maintained by hand: the pipeline doesn't generate them. To release a new provider version, change `REF` (the commit of the provider's release tag) and `SHA512` in `ports/split-openfeature-client/portfile.cmake` and `version` in its `vcpkg.json`, then record it with `vcpkg x-add-version split-openfeature-client --x-builtin-ports-root=ports --x-builtin-registry-versions-dir=versions` and open a pull request. `openfeature-cpp-sdk` builds the OpenFeature SDK, which upstream builds with Bazel only, with this port's own `CMakeLists.txt`; update it the same way when the provider needs a newer SDK.

To test such a change before merging, push the branch and run the pipeline by hand on that branch with `dry_run` true, `registry_branch` set to the branch, and `tag` set to the current cpp-client release tag. When the registry already has that release, a dry run installs the registry as it is on the branch and builds every consumer, the provider's included.

### Port-only fixes

To fix a port without a new SDK release (for example, a dependency change in the in-repo port), merge the fix to cpp-client. Then run the pipeline by hand with the release tag and `port_version` set to the next number (1, 2, …). The port-version only applies to a version the registry already has.

Note that the port is still generated from the in-repo port at the tag. A fix that only exists on cpp-client `main` needs a new release tag, or a change to the generator here.

### Running it locally

```sh
export VCPKG_ROOT=/path/to/vcpkg   # a full clone at the release in use, bootstrapped
DRY_RUN=true tools/release.sh split-client-side-v0.2.0
```

A dry run generates, versions and tests on a local branch and pushes nothing. Reading cpp-client from Harness Code may need `HC_TOKEN`.
