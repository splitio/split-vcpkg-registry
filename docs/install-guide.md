# Installing the Harness FME C++ SDK and OpenFeature provider with vcpkg

<!-- Maintainers: the pipeline split_vcpkg_registry_check_guide (tools/check-guide.sh) builds and runs every code block
     that has an "example:" comment before it, exactly as written here. Keep the comments when you edit a block. -->

This guide covers two ways to use Harness FME feature flags from C++ through vcpkg:

- **Through OpenFeature** (recommended if you already use, or plan to use, the OpenFeature API): install `split-openfeature-client`.
- **The SDK directly**: install `split-client-side`.

Both come from the Harness FME vcpkg registry. You only list the package you use; vcpkg brings in everything it depends on.

| You list | vcpkg also installs |
|---|---|
| `split-openfeature-client` | `split-client-side`, `split-commons`, `openfeature-cpp-sdk`, `abseil`, `nlohmann-json` |
| `split-client-side` | `split-commons` |

## 1. Requirements

- A C++17 (or newer) compiler and CMake 3.24 or newer. Tested on Linux x64 (Ubuntu 22.04) with GCC 11 (C++20) and GCC 13 (C++17).
- Git and vcpkg. Tested with vcpkg release `2026.10.16`.
- A Harness FME **client-side** SDK key. A server-side key does not work with this SDK.
- The libraries are built as static libraries.

The SDK and provider are in beta.

## 2. Install vcpkg

Skip this if you already have vcpkg.

```sh
git clone https://github.com/microsoft/vcpkg.git
cd vcpkg
git checkout 2026.10.16
./bootstrap-vcpkg.sh -disableMetrics
export VCPKG_ROOT="$PWD"
```

## 3. Add the Harness FME registry to your project

In your project's root directory, create `vcpkg-configuration.json`:

<!-- example: openfeature/vcpkg-configuration.json sdk/vcpkg-configuration.json -->
```json
{
  "default-registry": {
    "kind": "git",
    "repository": "https://github.com/microsoft/vcpkg",
    "baseline": "9eec002df1cd109f8f104cd966a763daf9751489"
  },
  "registries": [
    {
      "kind": "git",
      "repository": "https://github.com/splitio/split-vcpkg-registry",
      "baseline": "2aaff96e8611422e68f386edc3b1d94fcde32720",
      "packages": [
        "split-commons",
        "split-client-side",
        "split-server-side",
        "openfeature-cpp-sdk",
        "split-openfeature-client"
      ]
    }
  ]
}
```

- The vcpkg `baseline` above is vcpkg release 2026.10.16, the release we test with. To use a different release, run `git -C "$VCPKG_ROOT" rev-parse <tag>^{commit}` and use that commit.
- The registry `baseline` above is the 0.3.0-beta prerelease: `split-openfeature-client` 0.3.0-beta, the SDK packages (`split-commons`, `split-client-side`, `split-server-side`) at 0.3.0-beta, and `openfeature-cpp-sdk` 0.1.5. The baseline selects which versions you get. To pick up a newer release later, move it to the latest commit: `git ls-remote https://github.com/splitio/split-vcpkg-registry HEAD`.
- Keep the `packages` list as shown. It tells vcpkg that these packages come from the Harness FME registry and not the default one.

## 4. Use the OpenFeature provider

### 4.1 Declare the dependency

Create `vcpkg.json` next to `vcpkg-configuration.json`:

<!-- example: openfeature/vcpkg.json -->
```json
{
  "dependencies": [ "split-openfeature-client" ]
}
```

### 4.2 Link it from CMake

`CMakeLists.txt`:

<!-- example: openfeature/CMakeLists.txt -->
```cmake
cmake_minimum_required(VERSION 3.24)
project(my_app LANGUAGES CXX)

find_package(split-openfeature-client CONFIG REQUIRED)

add_executable(my_app main.cpp)
target_compile_features(my_app PRIVATE cxx_std_17)
target_link_libraries(my_app PRIVATE split::openfeature_client)
```

The `split::openfeature_client` target brings the include paths and libraries of the provider, the client-side SDK, the OpenFeature SDK and Abseil. You don't need a separate `find_package` for any of them.

### 4.3 Evaluate flags

`main.cpp`:

<!-- example: openfeature/main.cpp -->
```cpp
#include <chrono>
#include <memory>
#include <string>
#include <thread>

#include <openfeature/openfeature_api.h>
#include <split/openfeature/client_side.hpp>

int main() {
    // 1. Create the Harness FME factory with your client-side SDK key and the key (user or device) to evaluate for.
    split::client_side::Config config;
    auto factory = split::client_side::SplitFactory::Create("YOUR_CLIENT_SIDE_SDK_KEY", "user-123", config);

    // 2. Register the provider with OpenFeature. SetProviderAndWait waits until the SDK is ready, up to the
    //    provider's ready timeout (10 seconds by default).
    auto& api = openfeature::OpenFeatureAPI::GetInstance();
    api.SetProviderAndWait(std::make_shared<split::client_side::OpenFeatureProvider>(factory));

    // 3. Evaluate flags. With no evaluation context, the factory's key ("user-123") is used.
    auto client = api.GetClient();
    bool new_checkout = client->GetBooleanValue("new_checkout", false);
    std::string theme = client->GetStringValue("theme", "light");

    // Another targeting key has its own client and readiness. Start it and wait before evaluating for that user.
    auto other_sdk_client = factory.client("user-456");
    const auto other_deadline = std::chrono::steady_clock::now() + std::chrono::seconds(10);
    while (!other_sdk_client.IsReady() && std::chrono::steady_clock::now() < other_deadline) {
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
    if (other_sdk_client.IsReady()) {
        auto other_user = openfeature::EvaluationContext::Builder().WithTargetingKey("user-456").Build();
        bool other_checkout = client->GetBooleanValue("new_checkout", false, other_user);
    } else {
        // Handle the ready timeout for user-456.
    }

    // 4. Shut down before exiting. This also destroys the factory and flushes impressions and events.
    api.Shutdown();
    return 0;
}
```

What to know:

- **Supported types:** boolean, string, integer, double and object.
- **The treatment is the variant:** each value is parsed from the flag's treatment. A treatment that can't be parsed to the requested type returns your default with `PARSE_ERROR`. A flag that doesn't exist (treatment `control`) returns your default with `FLAG_NOT_FOUND`.
- **Flag configuration:** the treatment's configuration is in the flag metadata under `config`.
- **Before the SDK is ready:** evaluations return your default with `PROVIDER_NOT_READY` and don't wait. Once the SDK is ready, later evaluations return real values. `SetProviderAndWait` covers only the factory's default key; an explicit targeting key has its own readiness, which is why the example waits for `factory.client("user-456")` before evaluating for that user.
- **Ready timeout:** if the SDK isn't ready within the provider's ready timeout, the provider stays in `ERROR` status, although evaluations recover once the SDK is ready. To change the timeout, pass it as the second argument: `OpenFeatureProvider(factory, std::chrono::seconds(5))`.
- **Bucketing key:** you can add a `bucketingKey` attribute to the evaluation context, together with a targeting key.
- **Reserved attributes:** `targetingKey`, `trafficType` and `bucketingKey` are not forwarded as Harness FME attributes. Other context attributes are.
- **Not supported yet:** tracking and configuration-change events. The OpenFeature C++ SDK 0.1.5 has no API for them. For tracking, call the SDK directly: `factory.client().Track(...)`.

## 5. Use the SDK directly (without OpenFeature)

Use the same `vcpkg-configuration.json` as in section 3.

`vcpkg.json`:

<!-- example: sdk/vcpkg.json -->
```json
{
  "dependencies": [ "split-client-side" ]
}
```

`CMakeLists.txt`:

<!-- example: sdk/CMakeLists.txt -->
```cmake
cmake_minimum_required(VERSION 3.24)
project(my_app LANGUAGES CXX)

find_package(split-client-side CONFIG REQUIRED)

add_executable(my_app main.cpp)
target_compile_features(my_app PRIVATE cxx_std_17)
target_link_libraries(my_app PRIVATE split::client_side)
```

`main.cpp`:

<!-- example: sdk/main.cpp -->
```cpp
#include <chrono>
#include <thread>

#include <split/client_side.hpp>

int main() {
    auto factory = split::client_side::SplitFactory::Create("YOUR_CLIENT_SIDE_SDK_KEY", "user-123");
    auto client = factory.client();

    // Create returns before synchronization finishes. Wait for this key, with a deadline, before evaluating.
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(10);
    while (!client.IsReady() && std::chrono::steady_clock::now() < deadline) {
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }

    if (client.IsReady()) {
        if (client.GetTreatment("new_checkout") == "on") {
            // ...
        }
        client.Track("user", "checkout", 42.0);
    } else {
        // Handle the ready timeout.
    }

    // Destroy after evaluation and tracking. This also flushes impressions and events.
    factory.Destroy();
    return 0;
}
```

Until the SDK is ready, `GetTreatment` returns `control`. The example polls `client.IsReady()` with a 10-second deadline and skips evaluation and tracking if readiness times out; you can use the `kSdkReady` and `kSdkReadyTimedOut` events instead. Defaults such as the ready timeout (10 seconds), polling intervals and queue sizes can all be changed in `split::client_side::Config`.

## 6. Build

```sh
cmake -S . -B build -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_TOOLCHAIN_FILE="$VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
cmake --build build
```

vcpkg downloads and builds the dependencies during the first configure. The first build takes several minutes, mostly for Abseil; later builds reuse vcpkg's binary cache.

## 7. Troubleshooting

- **"`split-openfeature-client` not found" or "unknown package":** check that `vcpkg-configuration.json` sits next to `vcpkg.json`, that the registry `baseline` is a commit of the Harness FME registry, and that the package is in the `packages` list.
- **Abseil version errors:** don't add an Abseil override. The provider and the OpenFeature SDK are built against the Abseil your vcpkg baseline provides.
- **Linking errors about Abseil or OpenFeature:** link `split::openfeature_client` and nothing else from these packages. It carries all its dependencies.
- **Flags always return the default:** check that you use a client-side SDK key, that the SDK became ready (for OpenFeature, `SetProviderAndWait` didn't time out), and that the flag exists in the environment of that key.
- **Logs:** the SDK writes warnings and errors to stderr. For more detail, set `Config::set_log_level(split::LogLevel::kDebug)`, or set the `SPLIT_LOG_LEVEL` environment variable (`debug`, `info`, `warn`, `error` or `none`) without rebuilding. To send the lines to your own logging system, use `Config::set_log_handler` (structured fields) or `Config::set_logger` (text).

## 8. Upgrading

1. Move the Harness FME registry `baseline` in `vcpkg-configuration.json` to a newer registry commit.
2. Reconfigure your build.

To pin an exact version instead, add `"overrides"` to `vcpkg.json`, for example `{ "name": "split-openfeature-client", "version-semver": "0.3.0-beta" }`.
