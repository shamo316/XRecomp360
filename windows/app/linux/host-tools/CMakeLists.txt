# Builds the two programs that read a game: ReXGlue's own tool with this project's repairs, and xexinfo.
# On the Mac they come with the app. Here the setup compiles them from the same source. linux/setup.sh calls it.
cmake_minimum_required(VERSION 3.25)
project(xrecomp360_host_tools LANGUAGES C CXX)
if(MINGW)  # ReXGlue loads its modules by their names without "lib"
  set(CMAKE_SHARED_LIBRARY_PREFIX "")
  set(CMAKE_SHARED_MODULE_PREFIX "")
endif()
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(REXSDK_DIR "" CACHE PATH "ReXGlue's source with SDKData/sdk-patches")
set(XEXINFO_DIR "" CACHE PATH "SDKData/xexinfo")
set(REXGLUE_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(REXGLUE_ENABLE_TRACY OFF CACHE BOOL "" FORCE)
add_subdirectory(${REXSDK_DIR} sdk EXCLUDE_FROM_ALL)
add_executable(xexinfo ${XEXINFO_DIR}/xexinfo.cpp)
# xexinfo.cpp takes SHA-256 from macOS. shim has the same two names.
target_include_directories(xexinfo PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/shim)
target_link_libraries(xexinfo PRIVATE rex::base rex::kernel)
