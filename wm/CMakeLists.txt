cmake_minimum_required(VERSION 3.25)
project(refraction-wm VERSION 3.0.9 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Network Qml Quick QuickControls2)
find_package(LayerShellQt REQUIRED)

add_executable(refraction-wm
    src/main.cpp
    src/wm_backend.hpp
    src/wm_backend.cpp
    qml/resources.qrc
)

target_include_directories(refraction-wm PRIVATE src)
target_compile_options(refraction-wm PRIVATE -Wall -Wextra -O2)
target_link_libraries(refraction-wm PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Network
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    LayerShellQt::Interface
)

add_executable(refraction-wm-ctl src/ctl_main.cpp)
target_compile_options(refraction-wm-ctl PRIVATE -Wall -Wextra -O2)

install(TARGETS refraction-wm refraction-wm-ctl RUNTIME DESTINATION bin)
