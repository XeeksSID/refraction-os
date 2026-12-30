cmake_minimum_required(VERSION 3.20)
project(sidpdf VERSION 1.5.0 LANGUAGES C CXX)

if(NOT CMAKE_BUILD_TYPE)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_AUTOMOC ON)

find_package(Qt6 REQUIRED COMPONENTS Widgets Svg)
find_package(Threads REQUIRED)
find_package(PkgConfig REQUIRED)

pkg_check_modules(MPG123 REQUIRED IMPORTED_TARGET libmpg123)
pkg_check_modules(PULSE_SIMPLE REQUIRED IMPORTED_TARGET libpulse-simple)

find_path(MUPDF_INCLUDE_DIR NAMES mupdf/fitz.h REQUIRED)
find_library(MUPDF_LIBRARY NAMES mupdf REQUIRED)
find_library(MUPDF_THIRD_LIBRARY NAMES mupdf-third)

set(MUPDF_EXTRA_LIBS "")
foreach(_lib freetype harfbuzz jbig2dec jpeg openjp2 gumbo mujs lcms2 lcms2mt png brotlidec z)
    find_library(_found_${_lib} NAMES ${_lib})
    if(_found_${_lib})
        list(APPEND MUPDF_EXTRA_LIBS ${_found_${_lib}})
    endif()
endforeach()

add_executable(sidpdf
    src/core/pdf_engine.h
    src/core/pdf_engine.c
    src/core/pdf_merger.h
    src/core/pdf_merger.c
    src/core/audio_engine.h
    src/core/audio_engine.c
    src/ui/RefractionTheme.h
    src/ui/RefractionTheme.cpp
    src/ui/IconButton.h
    src/ui/ProgressBar.h
    src/ui/TimeRibbon.h
    src/ui/TimeRibbon.cpp
    src/ui/CombineDialog.h
    src/ui/CombineDialog.cpp
    src/ui/SearchBar.h
    src/ui/SearchBar.cpp
    src/ui/NavigationPanel.h
    src/ui/NavigationPanel.cpp
    src/ui/PdfViewport.h
    src/ui/PdfViewport.cpp
    src/ui/MainWindow.h
    src/ui/MainWindow.cpp
    src/ui/main.cpp
)

target_include_directories(sidpdf PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/src/core
    ${CMAKE_CURRENT_SOURCE_DIR}/src/ui
    ${MUPDF_INCLUDE_DIR}
)

target_compile_options(sidpdf PRIVATE -O2)

target_link_libraries(sidpdf PRIVATE
    Qt6::Widgets
    Qt6::Svg
    ${MUPDF_LIBRARY}
    $<$<BOOL:${MUPDF_THIRD_LIBRARY}>:${MUPDF_THIRD_LIBRARY}>
    ${MUPDF_EXTRA_LIBS}
    PkgConfig::MPG123
    PkgConfig::PULSE_SIMPLE
    Threads::Threads
    m
)

install(TARGETS sidpdf RUNTIME DESTINATION bin)
