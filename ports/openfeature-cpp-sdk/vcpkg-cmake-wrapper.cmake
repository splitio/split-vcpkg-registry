# Runs in place of find_package(OpenFeature ...) under the vcpkg toolchain, for any spelling of the name.
#
# The Split OpenFeature provider finds the SDK through its own FindOpenFeature module. That module needs the SDK
# version in OpenFeature_VERSION (the SDK has no version header) and, when `openfeature::sdk` already exists, uses it
# as is. Loading this port's package config first gives it that target with its real Abseil dependencies, and the
# installed version. Then the original call runs unchanged, so a FindOpenFeature module still does its own checks.
if(NOT TARGET openfeature::sdk)
    _find_package(openfeature CONFIG REQUIRED PATHS "${CMAKE_CURRENT_LIST_DIR}" NO_DEFAULT_PATH)
endif()
if(NOT OpenFeature_VERSION)
    set(OpenFeature_VERSION "@OPENFEATURE_SDK_VERSION@")
endif()
_find_package(${ARGS})
