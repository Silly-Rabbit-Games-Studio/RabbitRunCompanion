cmake_minimum_required(VERSION 3.20)

project(RabbitRunCompanionArcExtension LANGUAGES CXX)

enable_testing()

add_executable(extension_lifecycle_tests
    tests/extension_lifecycle_tests.cpp)
target_compile_features(extension_lifecycle_tests PRIVATE cxx_std_20)
target_include_directories(extension_lifecycle_tests PRIVATE include)
target_compile_definitions(extension_lifecycle_tests PRIVATE RABBITRUN_EXTENSION_TESTING=1)

add_executable(event_converter_tests
    tests/event_converter_tests.cpp
    src/event_converter.cpp)
target_compile_features(event_converter_tests PRIVATE cxx_std_20)
target_include_directories(event_converter_tests PRIVATE include)

add_executable(pipe_server_tests
    tests/pipe_server_tests.cpp
    src/pipe_server.cpp)
target_compile_features(pipe_server_tests PRIVATE cxx_std_20)
target_include_directories(pipe_server_tests PRIVATE include)
target_link_libraries(pipe_server_tests PRIVATE advapi32 bcrypt)
target_compile_definitions(pipe_server_tests PRIVATE RABBITRUN_PIPE_TESTING=1)

if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/src/extension.cpp")
    add_library(arcdps_rabbitrun SHARED src/extension.cpp src/event_converter.cpp src/pipe_server.cpp)
    target_compile_features(arcdps_rabbitrun PRIVATE cxx_std_20)
    target_include_directories(arcdps_rabbitrun PUBLIC include)
    if(MSVC)
        target_compile_options(arcdps_rabbitrun PRIVATE /Brepro)
        target_link_options(arcdps_rabbitrun PRIVATE /Brepro)
    endif()
    set_target_properties(arcdps_rabbitrun PROPERTIES
        OUTPUT_NAME "arcdps_rabbitrun"
        CXX_EXTENSIONS OFF)
    target_sources(extension_lifecycle_tests PRIVATE src/extension.cpp src/event_converter.cpp src/pipe_server.cpp)
    target_link_libraries(extension_lifecycle_tests PRIVATE advapi32 bcrypt)
    target_link_libraries(arcdps_rabbitrun PRIVATE advapi32 bcrypt)
endif()

add_test(NAME extension_lifecycle_tests COMMAND extension_lifecycle_tests)
add_test(NAME event_converter_tests COMMAND event_converter_tests)
add_test(NAME pipe_server_tests COMMAND pipe_server_tests)
