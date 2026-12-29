cmake_minimum_required(VERSION 3.25)
project(xexinfo LANGUAGES CXX)
set(CMAKE_CXX_STANDARD 23)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
find_package(rexglue REQUIRED CONFIG)
add_executable(xexinfo xexinfo.cpp)
# Only the BSD licensed libraries. The GPL licensed rexglue tool is not linked.
target_link_libraries(xexinfo PRIVATE rex::base rex::kernel)
