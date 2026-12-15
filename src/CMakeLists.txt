# ---------------------------------------------------------------------------
# Source Directory Root: Orchestrate Modules and Top-Level Executables
# ---------------------------------------------------------------------------

add_subdirectory(platform)
add_subdirectory(data)
add_subdirectory(preprocess)
add_subdirectory(render)
add_subdirectory(command)
add_subdirectory(camera)
add_subdirectory(control)
add_subdirectory(ffi)
if(ANDROID)
    return()
endif()
add_subdirectory(app)
add_subdirectory(mcp)
add_executable(gs3d_mcp ${PROJECT_SOURCE_DIR}/tools/gs3d_mcp.cpp)
target_link_libraries(gs3d_mcp PRIVATE gs3d_mcp_core)
if(WIN32)
    target_link_libraries(gs3d_mcp PRIVATE ws2_32)
endif()
add_executable(gs3d_bench_bundle ${PROJECT_SOURCE_DIR}/tools/gs3d_bench_bundle.cpp)
target_link_libraries(gs3d_bench_bundle PRIVATE gs3d_preprocess)
if(WIN32)
    # 端到端探针：动态加载 gs3d_ffi.dll，验证「真实 Vulkan + 真实回读」下的
    # 同步出帧契约与相机惯性。单测和 Flutter 假引擎都覆盖不到这一层。
    # 运行前把 DLL 目录加进 PATH，见 docs/workbench-performance.md。
    add_executable(gs3d_ffi_probe ${PROJECT_SOURCE_DIR}/tools/gs3d_ffi_probe.cpp)
endif()
add_subdirectory(ui)

# ---------------------------------------------------------------------------
# Executables
# ---------------------------------------------------------------------------

# Main Interactive Viewer Executable
add_executable(GeoScatter3D
    main.cpp
    app/WelcomeWindow.cpp
    ui/WelcomePage.cpp
)

target_include_directories(GeoScatter3D PRIVATE
    ${PROJECT_SOURCE_DIR}/include
    ${PROJECT_SOURCE_DIR}/third_party/tomlplusplus/include
    ${PROJECT_SOURCE_DIR}/third_party/stb
    ${PROJECT_SOURCE_DIR}/third_party/nanosvg
    ${IMGUI_DIR}
    ${IMGUI_DIR}/backends
)

target_link_libraries(GeoScatter3D PRIVATE
    gs3d_app
)

copy_runtime_assets(GeoScatter3D)

add_custom_command(TARGET GeoScatter3D POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
            $<TARGET_FILE:GeoScatter3D>
            ${PROJECT_BINARY_DIR}/$<CONFIG>/$<TARGET_FILE_NAME:GeoScatter3D>
)

# Standalone Preprocessor Executable
add_executable(GeoScatter3DPreprocess
    preprocess_main.cpp
)

target_include_directories(GeoScatter3DPreprocess PRIVATE
    ${PROJECT_SOURCE_DIR}/include
)

target_link_libraries(GeoScatter3DPreprocess PRIVATE
    gs3d_preprocess
    gs3d_platform
    gs3d_app_support
)

copy_runtime_assets(GeoScatter3DPreprocess)

add_custom_command(TARGET GeoScatter3DPreprocess POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E copy_if_different
            $<TARGET_FILE:GeoScatter3DPreprocess>
            ${PROJECT_BINARY_DIR}/$<CONFIG>/$<TARGET_FILE_NAME:GeoScatter3DPreprocess>
)

# Ground-truth validator utility
add_executable(gs3d_groundtruth
    ${PROJECT_SOURCE_DIR}/tools/gs3d_groundtruth.cpp
)

target_include_directories(gs3d_groundtruth PRIVATE
    ${PROJECT_SOURCE_DIR}/include
)

target_link_libraries(gs3d_groundtruth PRIVATE
    gs3d_data
    gs3d_platform
)

copy_runtime_assets(gs3d_groundtruth)
