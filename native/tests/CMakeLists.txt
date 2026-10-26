# ---------------------------------------------------------------------------
# Test Suite & Benchmarks
# ---------------------------------------------------------------------------

set(CATCH_BUILD_TESTING OFF CACHE BOOL "" FORCE)
set(CATCH_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(CATCH_INSTALL_DOCS OFF CACHE BOOL "" FORCE)
set(CATCH_INSTALL_EXTRAS OFF CACHE BOOL "" FORCE)
add_subdirectory(${PROJECT_SOURCE_DIR}/third_party/catch2 ${CMAKE_CURRENT_BINARY_DIR}/catch2 EXCLUDE_FROM_ALL)

# Unit Tests

add_executable(GeoScatter3DThreadPoolTests
    ThreadPoolTests.cpp
)
target_include_directories(GeoScatter3DThreadPoolTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DThreadPoolTests PRIVATE
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ThreadPool
    COMMAND GeoScatter3DThreadPoolTests
)

add_executable(GeoScatter3DCpuInfoTests
    CpuInfoTests.cpp
)
target_include_directories(GeoScatter3DCpuInfoTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DCpuInfoTests PRIVATE
    gs3d_platform
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.CpuInfo
    COMMAND GeoScatter3DCpuInfoTests
)

add_executable(GeoScatter3DGs3dV2Tests
    Gs3dV2Tests.cpp
)
target_include_directories(GeoScatter3DGs3dV2Tests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DGs3dV2Tests PRIVATE
    gs3d_data
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.Gs3dV2
    COMMAND GeoScatter3DGs3dV2Tests
)

add_executable(GeoScatter3DGs3dExporterTests
    Gs3dExporterTests.cpp
)
target_include_directories(GeoScatter3DGs3dExporterTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DGs3dExporterTests PRIVATE
    gs3d_data
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.Gs3dExporter
    COMMAND GeoScatter3DGs3dExporterTests
)

add_executable(GeoScatter3DAppConfigTests
    AppConfigTests.cpp
)
target_include_directories(GeoScatter3DAppConfigTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/tomlplusplus/include
)
target_link_libraries(GeoScatter3DAppConfigTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.AppConfig
    COMMAND GeoScatter3DAppConfigTests
)

add_executable(GeoScatter3DViewportInteractionTests
    ViewportInteractionTests.cpp
)
target_include_directories(GeoScatter3DViewportInteractionTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DViewportInteractionTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ViewportInteraction
    COMMAND GeoScatter3DViewportInteractionTests
)

add_executable(GeoScatter3DLogTests
    LogTests.cpp
)
target_include_directories(GeoScatter3DLogTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DLogTests PRIVATE
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.Log
    COMMAND GeoScatter3DLogTests
)

add_executable(GeoScatter3DViewportCameraSystemTests
    ViewportCameraSystemTests.cpp
)
target_include_directories(GeoScatter3DViewportCameraSystemTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DViewportCameraSystemTests PRIVATE
    gs3d_viewport_camera
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ViewportCameraSystem
    COMMAND GeoScatter3DViewportCameraSystemTests
)

add_executable(GeoScatter3DWorkspaceManagerTests
    WorkspaceManagerTests.cpp
)
target_include_directories(GeoScatter3DWorkspaceManagerTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DWorkspaceManagerTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.WorkspaceManager
    COMMAND GeoScatter3DWorkspaceManagerTests
)

add_executable(GeoScatter3DBenchmarkSessionTests
    BenchmarkSessionTests.cpp
)
target_include_directories(GeoScatter3DBenchmarkSessionTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DBenchmarkSessionTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.BenchmarkSession
    COMMAND GeoScatter3DBenchmarkSessionTests
)

add_executable(GeoScatter3DViewportPresentationStateTests
    ViewportPresentationStateTests.cpp
)
target_include_directories(GeoScatter3DViewportPresentationStateTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DViewportPresentationStateTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ViewportPresentationState
    COMMAND GeoScatter3DViewportPresentationStateTests
)

add_executable(GeoScatter3DDataTests
    Gs3dFormatTests.cpp
)
target_include_directories(GeoScatter3DDataTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DDataTests PRIVATE
    gs3d_preprocess
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.DataFormat
    COMMAND GeoScatter3DDataTests
)

add_executable(GeoScatter3DRuntimeLogicTests
    RuntimeLogicTests.cpp
)
target_include_directories(GeoScatter3DRuntimeLogicTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/tomlplusplus/include
)
target_link_libraries(GeoScatter3DRuntimeLogicTests PRIVATE
    gs3d_app_support
    gs3d_render
    gs3d_viewport_camera
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.RuntimeLogic
    COMMAND GeoScatter3DRuntimeLogicTests
)

add_executable(GeoScatter3DUiPanelRegistryTests
    UiPanelRegistryTests.cpp
)
target_include_directories(GeoScatter3DUiPanelRegistryTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/tomlplusplus/include
)
target_link_libraries(GeoScatter3DUiPanelRegistryTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(NAME GeoScatter3D.UiPanelRegistry COMMAND GeoScatter3DUiPanelRegistryTests)

add_executable(GeoScatter3DLayoutRegistryTests
    LayoutRegistryTests.cpp
)
target_include_directories(GeoScatter3DLayoutRegistryTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DLayoutRegistryTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(NAME GeoScatter3D.LayoutRegistry COMMAND GeoScatter3DLayoutRegistryTests)

add_executable(GeoScatter3DThemeRegistryTests
    ThemeRegistryTests.cpp
)
target_include_directories(GeoScatter3DThemeRegistryTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/tomlplusplus/include
)
target_link_libraries(GeoScatter3DThemeRegistryTests PRIVATE
    gs3d_ui
    Catch2::Catch2WithMain
)
add_test(NAME GeoScatter3D.ThemeRegistry COMMAND GeoScatter3DThemeRegistryTests)

add_executable(GeoScatter3DUserPreferencesTests
    UserPreferencesTests.cpp
)
target_include_directories(GeoScatter3DUserPreferencesTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/tomlplusplus/include
)
target_link_libraries(GeoScatter3DUserPreferencesTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(NAME GeoScatter3D.UserPreferences COMMAND GeoScatter3DUserPreferencesTests)

add_executable(GeoScatter3DViewerFrameClockTests
    ViewerFrameClockTests.cpp
)
target_include_directories(GeoScatter3DViewerFrameClockTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DViewerFrameClockTests PRIVATE
    gs3d_app_support
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ViewerFrameClock
    COMMAND GeoScatter3DViewerFrameClockTests
)

add_executable(GeoScatter3DComponentRegistryTests
    ComponentRegistryTests.cpp
)
target_include_directories(GeoScatter3DComponentRegistryTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DComponentRegistryTests PRIVATE
    gs3d_control
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ComponentRegistry
    COMMAND GeoScatter3DComponentRegistryTests
)

add_executable(GeoScatter3DJsonRpcTests
    JsonRpcTests.cpp
)
target_include_directories(GeoScatter3DJsonRpcTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DJsonRpcTests PRIVATE
    gs3d_control
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.JsonRpc
    COMMAND GeoScatter3DJsonRpcTests
)

# 单一语义命令层：动作注册表是 FFI/TCP/MCP/CLI 共用的唯一实现。
add_executable(GeoScatter3DActionRegistryTests
    ActionRegistryTests.cpp
)
target_include_directories(GeoScatter3DActionRegistryTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${NLOHMANN_JSON_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DActionRegistryTests PRIVATE
    gs3d_command
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ActionRegistry
    COMMAND GeoScatter3DActionRegistryTests
)

add_executable(GeoScatter3DControlPlaneTests
    ControlPlaneTests.cpp
)
target_include_directories(GeoScatter3DControlPlaneTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DControlPlaneTests PRIVATE
    gs3d_control
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.ControlPlane
    COMMAND GeoScatter3DControlPlaneTests
)

add_executable(GeoScatter3DTileStreamingTests
    TileStreamingTests.cpp
)
target_include_directories(GeoScatter3DTileStreamingTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DTileStreamingTests PRIVATE
    gs3d_app_support
    gs3d_render
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.TileStreaming
    COMMAND GeoScatter3DTileStreamingTests
)

add_executable(GeoScatter3DGpuInfoTests
    VulkanGpuInfoTests.cpp
)
target_include_directories(GeoScatter3DGpuInfoTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DGpuInfoTests PRIVATE
    gs3d_render
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.GpuInfo
    COMMAND GeoScatter3DGpuInfoTests
)

add_executable(GeoScatter3DVulkanCoreContractTests
    VulkanCoreContractTests.cpp
)
target_include_directories(GeoScatter3DVulkanCoreContractTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DVulkanCoreContractTests PRIVATE
    Vulkan::Vulkan
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.VulkanCoreContract
    COMMAND GeoScatter3DVulkanCoreContractTests
)

# 引擎宿主 / 帧通道：渲染线程独占 Vulkan、非阻塞帧读取契约。
add_executable(GeoScatter3DEngineHostTests
    EngineHostTests.cpp
)
target_include_directories(GeoScatter3DEngineHostTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/stb
)
target_compile_definitions(GeoScatter3DEngineHostTests PRIVATE
    GS3D_TEST_SHADER_DIR="${GS3D_GENERATED_SHADER_DIR}"
    GS3D_TEST_BENCH_BUNDLE="${PROJECT_SOURCE_DIR}/tmp/bench-bundle-1m"
)
target_link_libraries(GeoScatter3DEngineHostTests PRIVATE
    gs3d_engine_core
    Vulkan::Vulkan
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.EngineHost
    COMMAND GeoScatter3DEngineHostTests
)
if(NOT ANDROID)
    # 测试需要真实 SPIR-V（内核创建会读取 point.vert.spv / point.frag.spv）。
    add_dependencies(GeoScatter3DEngineHostTests gs3d_shaders)
endif()

# 窗口/交换链呈现通路（Win32 隐藏窗口提供真实 surface；无 Vulkan 时跳过）。
add_executable(GeoScatter3DPresentSurfaceTests
    PresentSurfaceTests.cpp
)
target_include_directories(GeoScatter3DPresentSurfaceTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${PROJECT_SOURCE_DIR}/third_party/stb
)
target_compile_definitions(GeoScatter3DPresentSurfaceTests PRIVATE
    GS3D_TEST_SHADER_DIR="${GS3D_GENERATED_SHADER_DIR}"
    # 带瓦片 sidecar 的 bench bundle（tools/gs3d_bench_bundle 生成，tmp/ 已 gitignore）：
    # 缺失时瓦片相关用例自行跳过。
    GS3D_TEST_BENCH_DEV_BUNDLE="${PROJECT_SOURCE_DIR}/tmp/bench-dev"
)
target_link_libraries(GeoScatter3DPresentSurfaceTests PRIVATE
    gs3d_engine_core
    gs3d_render
    gs3d_data
    Vulkan::Vulkan
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.PresentSurface
    COMMAND GeoScatter3DPresentSurfaceTests
)
if(NOT ANDROID)
    add_dependencies(GeoScatter3DPresentSurfaceTests gs3d_shaders)
endif()

# 大规模点云 LOD 链（纯 CPU 逻辑，不依赖 Vulkan）。
add_executable(GeoScatter3DLodBuilderTests
    LodBuilderTests.cpp
)
target_include_directories(GeoScatter3DLodBuilderTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DLodBuilderTests PRIVATE
    gs3d_engine_core
    Vulkan::Vulkan
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.LodBuilder
    COMMAND GeoScatter3DLodBuilderTests
)

# Python Script Quality Gate Tests

add_test(
    NAME GeoScatter3D.IncludeDeps
    COMMAND ${Python3_EXECUTABLE}
            ${PROJECT_SOURCE_DIR}/scripts/check_include_deps.py
)

add_test(
    NAME GeoScatter3D.EngineeringGuardrails
    COMMAND ${Python3_EXECUTABLE}
            ${PROJECT_SOURCE_DIR}/scripts/check_engineering_guardrails.py
)

# Fresh-clone smoke test: a tracked CSV is converted into a bundle, exercising
# config resolution and the standalone preprocessor, without requiring a window
# server or physical GPU.
#
# 产物固定写在**构建树**（test-fixtures/）：过去跑的是源树 config/sample-viewer.toml
# （输出到源树 data/），于是只要源树里还留着上次的产物，测试就在吃陈旧数据；
# 干净克隆反而 Not Run（可执行目标当时已丢失）。
set(GS3D_TEST_FIXTURE_DIR "${CMAKE_BINARY_DIR}/test-fixtures")
file(MAKE_DIRECTORY "${GS3D_TEST_FIXTURE_DIR}")
configure_file(
    "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/sample-preprocess.toml.in"
    "${GS3D_TEST_FIXTURE_DIR}/sample-preprocess.toml"
    @ONLY
)
add_test(
    NAME GeoScatter3D.FreshClonePreprocess
    COMMAND GeoScatter3DPreprocess
            --config
            ${GS3D_TEST_FIXTURE_DIR}/sample-preprocess.toml
)
set_tests_properties(
    GeoScatter3D.FreshClonePreprocess
    PROPERTIES
        WORKING_DIRECTORY ${CMAKE_BINARY_DIR}
        FIXTURES_SETUP gs3d_sample_bundle
        ENVIRONMENT
            "GS3D_USER_CONFIG_DIR=${CMAKE_BINARY_DIR}/test-user-config"
)

# The preprocessor smoke test must prove that its output is consumable,
# not merely that it exits successfully. This test reads the generated
# GS3D v2 source and tile data back through production readers.
add_executable(GeoScatter3DFreshCloneBundleTests
    FreshCloneBundleTests.cpp
)
target_include_directories(GeoScatter3DFreshCloneBundleTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_compile_definitions(GeoScatter3DFreshCloneBundleTests PRIVATE
    GS3D_SAMPLE_BUNDLE_DIR=\"${CMAKE_BINARY_DIR}/test-fixtures/sample-points.gs3d.bundle\"
)
target_link_libraries(GeoScatter3DFreshCloneBundleTests PRIVATE
    gs3d_data
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.FreshCloneBundle
    COMMAND GeoScatter3DFreshCloneBundleTests
)
set_tests_properties(
    GeoScatter3D.FreshCloneBundle
    PROPERTIES
        DEPENDS GeoScatter3D.FreshClonePreprocess
        FIXTURES_REQUIRED gs3d_sample_bundle
)

# MCP facade 纯逻辑：tools/list 必须与 actions.list 同源（不许二次翻译）。
add_executable(GeoScatter3DMcpFacadeTests
    McpFacadeTests.cpp
)
target_include_directories(GeoScatter3DMcpFacadeTests PRIVATE
    ${GS3D_INCLUDE_DIR}
    ${NLOHMANN_JSON_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DMcpFacadeTests PRIVATE
    gs3d_mcp_core
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.McpFacade
    COMMAND GeoScatter3DMcpFacadeTests
)

# 区域统计算法：A 组 C-ABI 与引擎动作 measure.region_stats 共用同一实现，
# 因此这里守的是「一份语义」而不是某个调用端。
add_executable(GeoScatter3DRegionStatsTests
    RegionStatsTests.cpp
)
target_include_directories(GeoScatter3DRegionStatsTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_link_libraries(GeoScatter3DRegionStatsTests PRIVATE
    gs3d_data
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.RegionStats
    COMMAND GeoScatter3DRegionStatsTests
)

# 无头呈现吞吐卡点（[perf][benchmark]）：复用引擎自身读数，不自研计时框架。
# 无 Vulkan 运行时的环境（CI 容器）里该用例主动跳过并打 WARN，因此它是
# 本地/自托管 GPU 机器的卡点；详见源文件头部注释。
add_executable(GeoScatter3DRenderThroughputTests
    RenderThroughputTests.cpp
)
target_include_directories(GeoScatter3DRenderThroughputTests PRIVATE
    ${GS3D_INCLUDE_DIR}
)
target_compile_definitions(GeoScatter3DRenderThroughputTests PRIVATE
    GS3D_TEST_SHADER_DIR="${GS3D_GENERATED_SHADER_DIR}"
)
target_link_libraries(GeoScatter3DRenderThroughputTests PRIVATE
    gs3d_engine_core
    Vulkan::Vulkan
    Catch2::Catch2WithMain
)
add_test(
    NAME GeoScatter3D.RenderThroughput
    COMMAND GeoScatter3DRenderThroughputTests
)
