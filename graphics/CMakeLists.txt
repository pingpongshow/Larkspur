cmake_minimum_required(VERSION 3.25)
project(larkspur-graphics VERSION 0.1.0 LANGUAGES CXX)
include(GNUInstallDirs)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_EXTENSIONS OFF)
if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE RelWithDebInfo)
endif()
set(SKIA /opt/larkspur/skia CACHE PATH "Where build-skia.sh installed Skia")

find_package(PkgConfig REQUIRED)
pkg_check_modules(DEPS REQUIRED IMPORTED_TARGET wayland-client wayland-egl egl glesv2 fontconfig freetype2
  harfbuzz harfbuzz-subset icu-uc icu-i18n libpng libjpeg libwebp libwebpdemux libwebpmux expat zlib)

add_library(larkspur-graphics SHARED src/canvas.cc src/film.cc src/gpu.cc src/grid.cc src/image.cc src/pdf.cc src/sheet.cc src/text.cc)
target_include_directories(larkspur-graphics PUBLIC include)
target_include_directories(larkspur-graphics SYSTEM PRIVATE ${SKIA})
# These must match how Skia itself was built.
target_compile_definitions(larkspur-graphics PRIVATE NDEBUG SK_RELEASE SK_GANESH SK_GL SK_R32_SHIFT=16
  SK_GAMMA_APPLY_TO_A8 SK_UNICODE_AVAILABLE SK_UNICODE_ICU_IMPLEMENTATION SK_FONTMGR_FONTCONFIG_AVAILABLE
  SK_TYPEFACE_FACTORY_FREETYPE)
target_compile_options(larkspur-graphics PRIVATE -Wall -Wextra -fno-rtti -fno-exceptions -fvisibility=hidden -fvisibility-inlines-hidden)
target_link_options(larkspur-graphics PRIVATE -Wl,--no-undefined -Wl,--gc-sections -Wl,--exclude-libs,ALL)
set(LIBS)
foreach(lib skparagraph skshaper skunicode_icu skunicode_core skia skcms)
  list(APPEND LIBS ${SKIA}/lib/lib${lib}.a)
endforeach()
target_link_libraries(larkspur-graphics PRIVATE -Wl,--start-group ${LIBS} -Wl,--end-group PkgConfig::DEPS dl pthread)
set_target_properties(larkspur-graphics PROPERTIES SOVERSION 0 VERSION ${PROJECT_VERSION})

file(CONFIGURE OUTPUT larkspur-graphics.pc @ONLY CONTENT
"prefix=@CMAKE_INSTALL_PREFIX@
Name: larkspur-graphics
Description: 2D drawing and text for Larkspur
Version: @PROJECT_VERSION@
Libs: -L\${prefix}/@CMAKE_INSTALL_LIBDIR@ -llarkspur-graphics
Cflags: -I\${prefix}/@CMAKE_INSTALL_INCLUDEDIR@
")
install(TARGETS larkspur-graphics)
install(FILES include/larkspur_graphics.h TYPE INCLUDE)
install(FILES ${CMAKE_BINARY_DIR}/larkspur-graphics.pc DESTINATION ${CMAKE_INSTALL_LIBDIR}/pkgconfig)

enable_testing()
add_executable(graphics-test tests/graphics_test.cc)
target_link_libraries(graphics-test PRIVATE larkspur-graphics PkgConfig::DEPS)
add_test(NAME graphics COMMAND graphics-test)
