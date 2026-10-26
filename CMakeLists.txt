cmake_minimum_required(VERSION 3.28.3)

project(GeoScatter3D VERSION 0.1.0 LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

if(MSVC)
    # Sources contain UTF-8 (Chinese) string literals; without /utf-8 MSVC
    # interprets them in the system code page and mangles or rejects them.
    add_compile_options(/utf-8)
endif()

# ---------------------------------------------------------------------------
# CTest 必须在顶层启用
#
# include(CTest) 内含 enable_testing()；只有顶层调用它，根构建目录才会递归收集
# 子目录用例。放在 native/ 下会让 `ctest --test-dir <build>` 报
# "No tests were found!!!" 且**退出码仍为 0**（实测踩过，见 2026-10-26 搬迁）。
# ---------------------------------------------------------------------------
include(CTest)

# ---------------------------------------------------------------------------
# 目录职责
#
# 原生内核（C++/Vulkan/C-ABI、着色器管线、C++ 单测、CPack 打包）整体在 native/ 下；
# Flutter 前台在 ui_flutter/ 下。根 CMakeLists 只负责工程声明与入口，不出现任何
# 目标定义或路径拼接——布局变量在 native/CMakeLists.txt 里单点声明。
# ---------------------------------------------------------------------------
add_subdirectory(native)
