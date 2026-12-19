cmake_minimum_required(VERSION 3.25)
project(refraction-shell VERSION 3.0.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

find_package(PkgConfig REQUIRED)
pkg_check_modules(PULSE REQUIRED IMPORTED_TARGET libpulse)
pkg_check_modules(SYSTEMD REQUIRED IMPORTED_TARGET libsystemd)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Qml Quick QuickControls2 DBus Svg)
find_package(LayerShellQt REQUIRED)

# 1. Main Resident GPU Shell Daemon (/usr/bin/refraction-shell)
add_executable(refraction-shell
    src/main.cpp
    src/core/theme_engine.hpp
    src/core/theme_engine.cpp
    src/core/wayfire_ipc.hpp
    src/core/wayfire_ipc.cpp
    src/core/audio_backend.hpp
    src/core/audio_backend.cpp
    src/core/system_telemetry.hpp
    src/core/system_telemetry.cpp
    src/core/layer_bridge.hpp
    src/core/layer_bridge.cpp
    src/core/shell_ipc.hpp
    src/core/shell_ipc.cpp
    qml/resources.qrc
)

target_include_directories(refraction-shell PRIVATE src)
target_compile_options(refraction-shell PRIVATE -Wall -Wextra -O2)
target_link_libraries(refraction-shell PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::DBus
    Qt6::Svg
    LayerShellQt::Interface
    PkgConfig::PULSE
    PkgConfig::SYSTEMD
)

# 2. Sub-millisecond Pure-POSIX Shell CLI (/usr/bin/refraction-ctl)
add_executable(refraction-ctl src/ctl/main.cpp)
target_compile_options(refraction-ctl PRIVATE -Wall -Wextra -O2)

# 3. Zero-Resident-RAM Idle HDD Warmer (/usr/bin/refraction-warmer)
add_executable(refraction-warmer src/warmer/main.cpp)
target_compile_options(refraction-warmer PRIVATE -Wall -Wextra -O2)

install(TARGETS refraction-shell refraction-ctl refraction-warmer RUNTIME DESTINATION bin)
