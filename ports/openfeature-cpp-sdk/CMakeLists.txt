# CMake build for the OpenFeature C++ SDK, which upstream builds with Bazel only. It mirrors the Bazel targets under
# openfeature/ (the SDK, the logging hook and the in-memory provider) as one static library, and installs the
# `openfeature::sdk` target with a CMake package config.
cmake_minimum_required(VERSION 3.24)
project(openfeature-cpp-sdk VERSION ${OPENFEATURE_SDK_VERSION} LANGUAGES CXX)

if(NOT DEFINED CMAKE_CXX_STANDARD)
    set(CMAKE_CXX_STANDARD 17)
endif()
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

find_package(absl CONFIG REQUIRED)
find_package(Threads REQUIRED)

include(GNUInstallDirs)
include(CMakePackageConfigHelpers)

file(GLOB sources CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/openfeature/*.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/openfeature/hooks/*.cpp"
    "${CMAKE_CURRENT_SOURCE_DIR}/openfeature/memory_provider/*.cpp")

# Named openfeature_cpp, with no debug postfix: the Split provider's FindOpenFeature looks the library up by this name.
add_library(openfeature_cpp STATIC ${sources})
add_library(openfeature::sdk ALIAS openfeature_cpp)
set_target_properties(openfeature_cpp PROPERTIES EXPORT_NAME sdk POSITION_INDEPENDENT_CODE ON)
target_compile_features(openfeature_cpp PUBLIC cxx_std_17)
target_include_directories(openfeature_cpp PUBLIC
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)
target_link_libraries(openfeature_cpp PUBLIC
    absl::base absl::no_destructor absl::status absl::statusor absl::strings absl::time Threads::Threads)

install(TARGETS openfeature_cpp EXPORT openfeature-targets
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(DIRECTORY openfeature DESTINATION ${CMAKE_INSTALL_INCLUDEDIR} FILES_MATCHING PATTERN "*.h")

set(package_dir "${CMAKE_INSTALL_DATAROOTDIR}/openfeature")
configure_package_config_file(openfeature-config.cmake.in
    "${CMAKE_CURRENT_BINARY_DIR}/openfeature-config.cmake"
    INSTALL_DESTINATION "${package_dir}")
write_basic_package_version_file("${CMAKE_CURRENT_BINARY_DIR}/openfeature-config-version.cmake"
    VERSION ${PROJECT_VERSION} COMPATIBILITY SameMinorVersion)
install(EXPORT openfeature-targets FILE openfeature-targets.cmake NAMESPACE openfeature::
    DESTINATION "${package_dir}")
install(FILES
    "${CMAKE_CURRENT_BINARY_DIR}/openfeature-config.cmake"
    "${CMAKE_CURRENT_BINARY_DIR}/openfeature-config-version.cmake"
    DESTINATION "${package_dir}")
