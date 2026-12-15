# ---------------------------------------------------------------------------
# Engine core + C-ABI façade for Flutter and other frontends
# ---------------------------------------------------------------------------

add_library(gs3d_engine_core STATIC
    ../app/session/TilePointCache.cpp
    EngineHost.cpp
    FrameChannel.cpp
    HeadlessRenderKernel.cpp
    PointPick.cpp
    LodBuilder.cpp
)

set_target_properties(gs3d_engine_core PROPERTIES
    POSITION_INDEPENDENT_CODE ON
)

target_include_directories(gs3d_engine_core PUBLIC
    ${PROJECT_SOURCE_DIR}/include
    ${PROJECT_SOURCE_DIR}/third_party/stb
)

target_link_libraries(gs3d_engine_core PUBLIC
    gs3d_data
    gs3d_render
    gs3d_camera_core
    gs3d_preprocess
    Vulkan::Vulkan
)

# 单进程引擎只公开跨端共用的 C 接口。
set(GS3D_FFI_SOURCES
    Gs3dEngineApi.cpp
    EngineActions.cpp
)

if(ANDROID)
    # 平台 surface 适配层（JNI）：ANativeWindow → surface 句柄，形如 C ABI。
    list(APPEND GS3D_FFI_SOURCES AndroidSurfaceJni.cpp)
endif()

add_library(gs3d_ffi SHARED ${GS3D_FFI_SOURCES})

target_include_directories(gs3d_ffi PUBLIC
    ${PROJECT_SOURCE_DIR}/include
    ${PROJECT_SOURCE_DIR}/third_party/stb
)

target_link_libraries(gs3d_ffi PRIVATE
    gs3d_engine_core
    gs3d_data
    gs3d_platform
    gs3d_preprocess
    gs3d_control
    gs3d_command
    Vulkan::Vulkan
)

if(WIN32)
    target_link_libraries(gs3d_ffi PRIVATE comdlg32 ole32 shell32 ws2_32)
endif()

if(ANDROID)
    # log   : util/Log.hpp 在 Android 上走 __android_log_write（app 的
    #         stdout/stderr 不进 logcat），该符号由 NDK 的 liblog 提供；
    # android: ANativeWindow_fromSurface / ANativeWindow_release。
    target_link_libraries(gs3d_ffi PRIVATE log android)
endif()

target_compile_definitions(gs3d_ffi PRIVATE GS3D_FFI_EXPORTS)

if(NOT ANDROID)
    add_dependencies(gs3d_ffi gs3d_shaders)
endif()
