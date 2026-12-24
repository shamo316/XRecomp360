# Static program prototype for ReXGlue 0.15.0 (RecompStudio roadmap 4.2).
#
# Links the SDK, every module it normally loads with dlopen, and one recompiled executable into one
# program. The SDK source is used as it is: this file changes how it is built, not what it says.
#
#   cmake -S . -B <build> -G Ninja -DREXSDK_DIR=<unmodified SDK source, with submodules>
#         -DGENERATED_DIR=<codegen output folder> -DGAME_NAME=<ReXGlue project name>
cmake_minimum_required(VERSION 3.25)
project(rex_static_proto LANGUAGES C CXX)

set(REXSDK_DIR "" CACHE PATH "ReXGlue 0.15.0 source")
set(GENERATED_DIR "" CACHE PATH "Folder written by rexglue codegen")
set(GAME_NAME "" CACHE STRING "ReXGlue project name")
option(PROTO_SDL "Link the SDL3 drivers and SDL3 itself" ON)
option(PROTO_VULKAN "Link the Vulkan Xenos driver" ON)
option(PROTO_FULLY_STATIC "Also link libc and libstdc++ statically (needs PROTO_SDL=OFF)" OFF)

set(REXGLUE_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(REXGLUE_ENABLE_TRACY OFF CACHE BOOL "" FORCE)

# 1. The SDK writes "SHARED" in every add_library call. Build those libraries as static ones.
function(add_library name)
  set(args ${ARGN})
  if(NOT "IMPORTED" IN_LIST args)
    list(TRANSFORM args REPLACE "^SHARED$" "STATIC")
  endif()
  _add_library(${name} ${args})
endfunction()

# Nothing here is installed, and the SDK's install rules expect shared libraries.
function(install)
endfunction()
function(export)
endfunction()

add_subdirectory(${REXSDK_DIR} sdk EXCLUDE_FROM_ALL)

# rexgpu links the X11 and Wayland client libraries even when only the null driver is used.
if(NOT PROTO_VULKAN)
  foreach(property LINK_LIBRARIES INTERFACE_LINK_LIBRARIES)
    get_target_property(libraries rexgpu ${property})
    list(REMOVE_ITEM libraries ${X11_XCB_LIBRARIES} ${WAYLAND_LIBRARIES} X11-xcb X11 xcb
         wayland-client)
    set_target_properties(rexgpu PROPERTIES ${property} "${libraries}")
  endforeach()
endif()

# 2. Each module exports the same three C functions, found with dlsym. In one program those names
#    collide, so each file that declares a module gets its own prefix through a macro.
set(modules
    "rexfilesystem|src/filesystem/module_entry.cpp|filesystem"
    "rexxam|src/xam/module_entry.cpp|xam"
    "rexxbdm|src/xbdm/module_entry.cpp|xbdm"
    "rexkernel|src/kernel/module_entry.cpp|kernel"
    "rexhid|src/hid/module_entry.cpp|hid"
    "rexapu|src/apu/module_entry.cpp|apu"
    "rexui|src/ui/module_entry.cpp|ui"
    "rexgpu|src/gpu/graphics_module.cpp|gpu"
    "rexgpu-xenos-null|src/gpu/xenos/null/null_xenos_provider.cpp|gpu_null")
if(PROTO_VULKAN)
  list(APPEND modules "rexgpu-xenos-vulkan|src/gpu/xenos/vulkan/vulkan_xenos_provider.cpp|gpu_vulkan")
endif()
if(PROTO_SDL)
  list(APPEND modules "rexhid-sdl3|src/hid/sdl3/sdl3_input_driver.cpp|hid_sdl3"
       "rexapu-sdl3|src/apu/sdl3/sdl3_audio_driver.cpp|apu_sdl3"
       "rexui-sdl3|src/ui/sdl3/sdl3_ui_driver.cpp|ui_sdl3")
endif()
set(module_targets "")
foreach(entry IN LISTS modules)
  string(REPLACE "|" ";" parts "${entry}")
  list(GET parts 0 target)
  list(GET parts 1 file)
  list(GET parts 2 id)
  set_property(SOURCE "${REXSDK_DIR}/${file}" TARGET_DIRECTORY ${target}
               APPEND PROPERTY COMPILE_DEFINITIONS
               ReXCreateInterface=ReXCreateInterface_${id}
               ReXEnumerateInterfaces=ReXEnumerateInterfaces_${id}
               ReXBuildIdentity=ReXBuildIdentity_${id})
  list(APPEND module_targets ${target})
endforeach()

# 3. The recompiled game, and an app that hands the module objects to the SDK's own hooks.
include("${GENERATED_DIR}/sources.cmake")
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
add_executable(proto src/main.cpp src/stub_drivers.cpp ${GENERATED_SOURCES})
target_include_directories(proto PRIVATE "${GENERATED_DIR}" "${GENERATED_DIR}/..")
target_compile_definitions(proto PRIVATE
  PROTO_INIT_HEADER="${GAME_NAME}_init.h" PROTO_NAME="${GAME_NAME}"
  REXGLUE_BUILD_CONFIG="$<CONFIG>"
  PROTO_SDL=$<BOOL:${PROTO_SDL}> PROTO_VULKAN=$<BOOL:${PROTO_VULKAN}>)
rexglue_apply_target_settings(proto)
rexglue_link_host_allocator(proto)

# The export tables register themselves from static constructors, and a normal static library drops
# objects nothing refers to. So every SDK library is linked whole.
set(whole rexbase rexppc rexapp ${module_targets})
set(whole_files "")
foreach(lib IN LISTS whole)
  list(APPEND whole_files "$<TARGET_FILE:${lib}>")
endforeach()
target_link_libraries(proto PRIVATE -Wl,--whole-archive ${whole_files} -Wl,--no-whole-archive
                                    ${whole})
if(CMAKE_CXX_FLAGS MATCHES "-femulated-tls")
  target_sources(proto PRIVATE src/emulated_tls_once.cpp)
endif()
if(PROTO_FULLY_STATIC)
  # Not -static-pie: the SDK links with --no-relax, and glibc's start code for a static PIE only
  # works after relaxation.
  target_link_options(proto PRIVATE -static)
endif()
