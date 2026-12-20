cmake_minimum_required(VERSION 3.25)
project(refraction-connectivity VERSION 2.9.6 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Qml Quick QuickControls2 DBus Svg)
find_package(LayerShellQt REQUIRED)

add_executable(refraction-connectivity
    src/main.cpp
    src/theme_and_icons.hpp
    src/wifi_backend.hpp
    src/wifi_backend.cpp
    src/bt_backend.hpp
    src/bt_backend.cpp
    qml/resources.qrc
)

target_include_directories(refraction-connectivity PRIVATE src)
target_compile_options(refraction-connectivity PRIVATE -Wall -Wextra -O2)
target_link_libraries(refraction-connectivity PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Network
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    Qt6::DBus
    Qt6::Svg
    LayerShellQt::Interface
)

install(TARGETS refraction-connectivity RUNTIME DESTINATION bin)
