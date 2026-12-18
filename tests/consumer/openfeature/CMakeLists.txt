cmake_minimum_required(VERSION 3.24)
project(consumer_openfeature LANGUAGES CXX)
# The OpenFeature provider: its package config finds split-client-side, Abseil and the OpenFeature SDK on its own.
find_package(split-openfeature-client CONFIG REQUIRED)
add_executable(openfeature openfeature.cpp)
target_compile_features(openfeature PRIVATE cxx_std_17)
target_link_libraries(openfeature PRIVATE split::openfeature_client)
