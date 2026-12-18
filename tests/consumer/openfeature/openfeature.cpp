#include <chrono>
#include <cstdio>
#include <memory>
#include <string>

#include <openfeature/openfeature_api.h>
#include <split/openfeature/client_side.hpp>

// Links the OpenFeature provider, the OpenFeature SDK and the Split client-side product, and evaluates through the
// OpenFeature API. The factory is refused (no such key) and does nothing, so every evaluation answers the default.
int main() {
    split::client_side::Config config;
    config.set_logger([](split::LogLevel, const std::string&) {});
    auto factory = split::client_side::SplitFactory::Create("not-a-real-key", "device-1", config);
    auto provider = std::make_shared<split::client_side::OpenFeatureProvider>(factory, std::chrono::milliseconds(0));
    if (provider->GetMetadata().name != "split") {
        std::fprintf(stderr, "unexpected provider name %s\n", provider->GetMetadata().name.c_str());
        return 1;
    }

    auto& api = openfeature::OpenFeatureAPI::GetInstance();
    api.SetProviderAndWait(provider);
    auto client = api.GetClient();
    const bool on = client->GetBooleanValue("any-flag", true);
    const bool off = client->GetBooleanValue("any-flag", false);
    api.Shutdown();
    if (!on || off) {
        std::fprintf(stderr, "the evaluations did not answer their defaults\n");
        return 1;
    }
    std::printf("%s on %s\n", split::ClientSideSdkVersion(), split::CommonsVersion());
    return 0;
}
