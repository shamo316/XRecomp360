# SPDX-License-Identifier: GPL-3.0-or-later
# Links ReXGlue 0.16.1 with the PS5 changes, one recompiled executable and its DLL files into one program. ../build.sh calls it.
# The way the modules are linked was tried on Linux first: tools/static-prototype of PS5 RecompForge.
cmake_minimum_required(VERSION 3.25)
project(recompforge_rex LANGUAGES C CXX)

set(REXSDK_DIR "" CACHE PATH "ReXGlue 0.16.1 source with the PS5 changes")
set(GENERATED_DIR "" CACHE PATH "Folder written by rexglue codegen")
set(GAME_NAME "" CACHE STRING "ReXGlue project name")
set(APP_ID LINUX CACHE STRING "The saves of each app have their own folder")
set(TITLE_DIR "" CACHE PATH "Has app_title.h with the name that the list of saved games shows and the version of the Mac app")
set(BUILD_ID "" CACHE STRING "Printed by the program")
set(MAIN main.cpp CACHE STRING "main.cpp for the test, game_main.cpp for a game")
set(HOOKS "" CACHE STRING "More source files of the game's project")
set(LD_LLD ld.lld CACHE STRING "ld.lld, llvm-nm and llvm-objcopy join the objects of a DLL")
set(LLVM_NM llvm-nm CACHE STRING "")
set(LLVM_OBJCOPY llvm-objcopy CACHE STRING "")

set(REXGLUE_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(REXGLUE_ENABLE_TRACY OFF CACHE BOOL "" FORCE)

# The SDK writes SHARED in every add_library call. Everything is static here, and nothing is installed.
function(add_library name)
  set(args ${ARGN})
  if(NOT "IMPORTED" IN_LIST args)
    list(TRANSFORM args REPLACE "^SHARED$" "STATIC")
  endif()
  _add_library(${name} ${args})
endfunction()
function(install)
endfunction()
function(export)
endfunction()

add_subdirectory(${REXSDK_DIR} sdk EXCLUDE_FROM_ALL)

set(UPDATE_FOLDER "/tmp/recompforge-updates" CACHE STRING "Where the program looks for a newer one, see app/update.h")
set(MARK_FOLDER "/tmp/recompforge/rexglue" CACHE STRING "Where the program notes that it tries an update")
set(MAKER 0 CACHE STRING "Which copy of the app makes it")
set(GAME_CHECK 0 CACHE STRING "The first bytes of the SHA-256 of default.xex")
set(BUILD_NUMBER 1 CACHE STRING "A small update must have a higher one")
set(TITLE_ID 0x4D5307E7 CACHE STRING "Of the Xbox 360 game. This one is of the made-up program")
option(PS5_FILES_ON_LINUX "Use the PS5 files that can also run on Linux, for ../tests/run.sh" OFF)
if(PS5_FILES_ON_LINUX)
  get_target_property(sources rexbase SOURCES)
  list(TRANSFORM sources REPLACE "^(fiber|mapped_memory|memory|utf8)_posix.cpp$" "\\1_ps5.cpp")
  set_target_properties(rexbase PROPERTIES SOURCES "${sources}")
endif()

if(NOT PS5)  # the driver of the console has no windows either
  foreach(property LINK_LIBRARIES INTERFACE_LINK_LIBRARIES)
    get_target_property(libraries rexgpu ${property})
    list(REMOVE_ITEM libraries ${X11_XCB_LIBRARIES} ${WAYLAND_LIBRARIES} X11-xcb X11 xcb wayland-client)
    set_target_properties(rexgpu PROPERTIES ${property} "${libraries}")
  endforeach()
endif()

# Each module exports the same three C functions, so each gets its own prefix.
set(module_targets "")
foreach(entry IN ITEMS
    "rexfilesystem|src/filesystem/module_entry.cpp|filesystem"
    "rexxam|src/xam/module_entry.cpp|xam"
    "rexxbdm|src/xbdm/module_entry.cpp|xbdm"
    "rexkernel|src/kernel/module_entry.cpp|kernel"
    "rexhid|src/hid/module_entry.cpp|hid"
    "rexapu|src/apu/module_entry.cpp|apu"
    "rexui|src/ui/module_entry.cpp|ui"
    "rexgpu|src/gpu/graphics_module.cpp|gpu"
    "rexgpu-xenos-null|src/gpu/xenos/null/null_xenos_provider.cpp|gpu_null"
    "rexgpu-xenos-vulkan|src/gpu/xenos/vulkan/vulkan_xenos_provider.cpp|gpu_vulkan")
  string(REPLACE "|" ";" parts "${entry}")
  list(GET parts 0 target)
  list(GET parts 1 file)
  list(GET parts 2 id)
  set_property(SOURCE "${REXSDK_DIR}/${file}" TARGET_DIRECTORY ${target} APPEND PROPERTY COMPILE_DEFINITIONS
               ReXCreateInterface=ReXCreateInterface_${id} ReXEnumerateInterfaces=ReXEnumerateInterfaces_${id}
               ReXBuildIdentity=ReXBuildIdentity_${id})
  list(APPEND module_targets ${target})
endforeach()

# Every generated file starts with the same large header, so it is compiled once and then only loaded.
function(use_generated_header target folder)
  file(GLOB header "${folder}/*_pch.h")
  list(LENGTH header count)
  if(count EQUAL 1)
    target_precompile_headers(${target} PRIVATE "${header}")
  endif()
endfunction()

include("${GENERATED_DIR}/sources.cmake")
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}")
set(MIHAWKGEN ../effects/mihawkgen/src/fg_common.cpp ../effects/mihawkgen/src/fg_neural.cpp ../effects/mihawkgen/src/fg_splat.cpp ../effects/mihawkgen/src/fg_vulkan.cpp)
if(PS5)
  # ../build.sh links the app, because an installed app needs another start and another C library than the toolkit's compiler adds.
  add_library(eboot STATIC ${MAIN} console_drivers.cpp console_screen.cpp trigger_overlay.cpp ../effects/picture_effects.cpp ../effects/ps5_compute_fx.cpp ${MIHAWKGEN} ../effects/mihawkgen/model.cpp save_copies.cpp saved_data_place.cpp ${HOOKS} ${GENERATED_SOURCES})
else()
  add_executable(eboot ${MAIN} console_drivers.cpp console_screen.cpp trigger_overlay.cpp ../effects/picture_effects.cpp ../effects/ps5_compute_fx.cpp ${MIHAWKGEN} ../effects/mihawkgen/model.cpp save_copies.cpp saved_data_place.cpp ${HOOKS} ${GENERATED_SOURCES})
  set_target_properties(eboot PROPERTIES SUFFIX ".elf")
  target_compile_options(eboot PRIVATE -fPIC)  # so that the same objects can also be linked as an update, as on the console
  # ../build.sh compiles these for the console, because an update is linked without the first one.
  target_sources(eboot PRIVATE update_start.c build_number.c ../tests/fake_modules.c)
  set_property(SOURCE build_number.c APPEND PROPERTY COMPILE_DEFINITIONS BUILD_NUMBER=${BUILD_NUMBER} TITLE_ID=${TITLE_ID} GAME_CHECK=${GAME_CHECK} MAKER=${MAKER} APP_ID="${APP_ID}")
  set_property(SOURCE update_start.c APPEND PROPERTY COMPILE_DEFINITIONS MARK_FOLDER="${MARK_FOLDER}")
endif()
if(PS5)
  target_sources(eboot PRIVATE "${REXSDK_DIR}/src/base/thread_variables_ps5.cpp" "${REXSDK_DIR}/src/base/remove_folder_ps5.cpp")
endif()
if(PS5_FILES_ON_LINUX)
  target_sources(eboot PRIVATE ../tests/fake_direct_memory.c ../tests/fake_console.c ../tests/fake_save_data.cpp)
endif()
target_include_directories(eboot PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/.." "${REXSDK_DIR}/thirdparty/Vulkan-Headers/include" "${REXSDK_DIR}/src" "${REXSDK_DIR}/thirdparty/imgui" "${GENERATED_DIR}" "${GENERATED_DIR}/.." "${GENERATED_DIR}/../..")
target_compile_definitions(eboot PRIVATE GAME_INIT_HEADER="${GAME_NAME}_init.h" GAME_NAME="${GAME_NAME}"
                           BUILD_ID="${BUILD_ID}" UPDATE_FOLDER="${UPDATE_FOLDER}" REXGLUE_BUILD_CONFIG="$<CONFIG>")
set_property(SOURCE ${MAIN} APPEND PROPERTY COMPILE_DEFINITIONS APP_ID="${APP_ID}")
set_property(SOURCE ../effects/picture_effects.cpp ../effects/ps5_compute_fx.cpp APPEND PROPERTY COMPILE_DEFINITIONS PS5_COMPUTE_FX_XRECOMP360)
set(MIHAWKGEN_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../effects/mihawkgen")
set_property(SOURCE ${MIHAWKGEN} APPEND PROPERTY COMPILE_OPTIONS -include "${MIHAWKGEN_DIR}/vulkan_for_mihawkgen.h" "-I${MIHAWKGEN_DIR}/include" -w)
set_property(SOURCE ../effects/mihawkgen/model.cpp APPEND PROPERTY COMPILE_DEFINITIONS MIHAWKGEN_MODEL="${MIHAWKGEN_DIR}/model/network.fgw")
set_property(SOURCE ../effects/mihawkgen/model.cpp APPEND PROPERTY OBJECT_DEPENDS "${MIHAWKGEN_DIR}/model/network.fgw")
if(TITLE_DIR)
  set_property(SOURCE ${MAIN} APPEND PROPERTY INCLUDE_DIRECTORIES "${TITLE_DIR}")
endif()
# Our own files must not get the header of the generated code.
get_target_property(own_files eboot SOURCES)
list(REMOVE_ITEM own_files ${GENERATED_SOURCES})
set_source_files_properties(${own_files} PROPERTIES SKIP_PRECOMPILE_HEADERS ON)
use_generated_header(eboot "${GENERATED_DIR}")
rexglue_apply_target_settings(eboot)
rexglue_link_host_allocator(eboot)

# Codegen lists the game's DLL files in dll_targets.cmake, as libraries of their own. Here each becomes one object of the program.
# linked_modules.cpp tells ReXGlue where their code is.
set(dll_names "")
if(EXISTS "${GENERATED_DIR}/dll_targets.cmake")
  set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${GENERATED_DIR}/dll_targets.cmake")
  file(READ "${GENERATED_DIR}/dll_targets.cmake" text)
  string(REGEX MATCHALL "add_library\\([^ ]+ SHARED" dll_names "${text}")
  list(TRANSFORM dll_names REPLACE "^add_library\\(([^ ]+) SHARED$" "\\1")
  string(REGEX MATCHALL "\n *include\\([^)]+/sources.cmake\\)" dll_folders "${text}")
  list(TRANSFORM dll_folders REPLACE "^\n *include\\((.+)/sources.cmake\\)$" "\\1")
  list(LENGTH dll_names count)
  list(LENGTH dll_folders folder_count)
  if(NOT count EQUAL folder_count)
    message(FATAL_ERROR "${GENERATED_DIR}/dll_targets.cmake is not in the form of ReXGlue 0.16.1")
  endif()
endif()
if(dll_names)
  set(declarations "")
  set(entries "")
  foreach(name folder IN ZIP_LISTS dll_names dll_folders)
    set(folder "${GENERATED_DIR}/../../${folder}")
    string(MAKE_C_IDENTIFIER "${name}" id)
    include("${folder}/sources.cmake")
    add_library(dll_${id} OBJECT ${GENERATED_SOURCES})
    target_include_directories(dll_${id} PRIVATE "${REXSDK_DIR}/src" "${folder}")
    target_compile_definitions(dll_${id} PRIVATE ReXRegisterModule=ReXRegisterModule_${id} ReXGetModuleImage=ReXGetModuleImage_${id})
    use_generated_header(dll_${id} "${folder}")
    rexglue_apply_target_settings(dll_${id})
    target_link_libraries(dll_${id} PRIVATE rexbase rexppc rexkernel)
    # CMake lists the compiled header with the objects, and the linker cannot read it.
    set(objects "$<FILTER:$<TARGET_OBJECTS:dll_${id}>,EXCLUDE,cmake_pch[.]hxx[.]pch>")
    add_custom_command(OUTPUT dll_${id}.o
      COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/hide-names.sh" "${LD_LLD}" "${LLVM_NM}" "${LLVM_OBJCOPY}" "${CMAKE_CURRENT_BINARY_DIR}/dll_${id}.o"
              ReXRegisterModule_${id},ReXGetModuleImage_${id} "${objects}"
      DEPENDS "${objects}" hide-names.sh COMMAND_EXPAND_LISTS VERBATIM)
    set_source_files_properties("${CMAKE_CURRENT_BINARY_DIR}/dll_${id}.o" PROPERTIES EXTERNAL_OBJECT ON GENERATED ON)
    target_sources(eboot PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/dll_${id}.o")
    string(APPEND declarations "extern \"C\" void ReXRegisterModule_${id}(rex::kernel::IFunctionRegistrar*);\nextern \"C\" const rex::ppc::PPCImage* ReXGetModuleImage_${id}();\n")
    string(APPEND entries "    {\"${name}\", ReXRegisterModule_${id}, ReXGetModuleImage_${id}},\n")
  endforeach()
  file(CONFIGURE OUTPUT linked_modules.cpp @ONLY CONTENT [=[
#include <rex/kernel/linked_module.h>
@declarations@
static constexpr rex::kernel::LinkedModule kModules[] = {
@entries@    {nullptr, nullptr, nullptr},
};
[[maybe_unused]] static const bool kSet = (rex::kernel::linked_modules = kModules, true);
]=])
  target_sources(eboot PRIVATE "${CMAKE_CURRENT_BINARY_DIR}/linked_modules.cpp")
  set_source_files_properties("${CMAKE_CURRENT_BINARY_DIR}/linked_modules.cpp" PROPERTIES SKIP_PRECOMPILE_HEADERS ON)
endif()

# Export tables register themselves from static constructors, so every library is linked whole.
set(whole rexbase rexppc rexapp ${module_targets})
set(whole_files "")
foreach(lib IN LISTS whole)
  list(APPEND whole_files "$<TARGET_FILE:${lib}>")
endforeach()
if(PS5)
  target_link_libraries(eboot PRIVATE ${whole})
  list(JOIN whole_files "\n" lines)
  file(GENERATE OUTPUT "${CMAKE_BINARY_DIR}/whole.txt" CONTENT "$<TARGET_FILE:eboot>\n${lines}\n")
else()
  target_link_libraries(eboot PRIVATE -Wl,--whole-archive ${whole_files} -Wl,--no-whole-archive ${whole})
endif()
