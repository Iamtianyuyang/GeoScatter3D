# ---------------------------------------------------------------------------
# Native core (C++20 / Vulkan / C-ABI) build definition
#
# 由根 CMakeLists.txt 唯一一次 add_subdirectory(native) 引入。本文件负责：
# 路径单点声明 -> 依赖与着色器管线 -> src/ 各模块 -> CLI 工具 -> C++ 单测 -> 打包。
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# 原生代码物理布局（单点声明）
#
# C++ 内核与头文件整体放在 native/ 下，与 Flutter 前台（ui_flutter/）平级。
# 所有子目录一律通过下面三个变量引用路径，不再各自拼 ${PROJECT_SOURCE_DIR}/include：
# 2026-10-26 的两次搬迁实测要改 52 处 CMake 路径 + 142 处文档引用；单点声明之后，
# 将来再挪目录只改这三行，且根 CMakeLists 完全不出现路径拼接。
# ---------------------------------------------------------------------------
set(GS3D_NATIVE_DIR "${CMAKE_CURRENT_LIST_DIR}")
set(GS3D_INCLUDE_DIR "${GS3D_NATIVE_DIR}/include")
set(GS3D_SRC_DIR "${GS3D_NATIVE_DIR}/src")

# ---------------------------------------------------------------------------
# Modular Subsystems
# ---------------------------------------------------------------------------

# External dependencies (Vulkan, GLFW, Threads, Python, nlohmann_json, glslang)
include(${GS3D_NATIVE_DIR}/cmake/Dependencies.cmake)

# Shader compilation pipeline (GLSL -> SPIR-V)
include(${GS3D_NATIVE_DIR}/cmake/Shaders.cmake)

# Source domain modules & executables (platform, data, render, ui, app, etc.)
add_subdirectory(src)

# 合成基准 bundle 生成器（粗尺度 LOD + 细尺度 tile 的真机/桌面验证资产）。
option(GS3D_BUILD_BENCH_BUNDLE_TOOL
    "Build the synthetic bundle generator used for large-dataset verification"
    ON
)
if(GS3D_BUILD_BENCH_BUNDLE_TOOL AND NOT ANDROID)
    add_executable(gs3d_bench_bundle tools/gs3d_bench_bundle.cpp)
    target_include_directories(gs3d_bench_bundle PRIVATE
        ${GS3D_INCLUDE_DIR}
    )
    target_link_libraries(gs3d_bench_bundle PRIVATE
        gs3d_data
        gs3d_preprocess
    )
else()
    # 保证 gs3d_shaders 等依赖目标在配置阶段即存在时行为一致。
    set(GS3D_BUILD_BENCH_BUNDLE_TOOL OFF)
endif()

# ---------------------------------------------------------------------------
# Testing Subsystem
# ---------------------------------------------------------------------------

# BUILD_TESTING 由根 CMakeLists.txt 的 include(CTest) 导出（enable_testing 必须在顶层，
# 否则根构建目录收集不到任何用例）。本文件只消费该开关。
if(BUILD_TESTING)
    add_subdirectory(tests)
endif()

# ---------------------------------------------------------------------------
# Packaging & Distribution (install & CPack) — desktop only
# ---------------------------------------------------------------------------

if(NOT ANDROID)
    include(${GS3D_NATIVE_DIR}/cmake/Packaging.cmake)
endif()
