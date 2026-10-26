# ---------------------------------------------------------------------------
# Camera Subsystem: Interactive Viewport Camera, Box Select, and Mouse Rays
# ---------------------------------------------------------------------------

add_library(gs3d_camera_core STATIC
    BoxSelect.cpp
    Camera.cpp
    CameraController.cpp
    CameraHub.cpp
    MouseRay.cpp
)

target_include_directories(gs3d_camera_core PUBLIC
    ${GS3D_INCLUDE_DIR}
)

add_library(gs3d_viewport_camera STATIC
    ${GS3D_SRC_DIR}/app/systems/ViewportCameraSystem.cpp
)

target_include_directories(gs3d_viewport_camera PUBLIC
    ${GS3D_INCLUDE_DIR}
)

target_link_libraries(gs3d_viewport_camera PUBLIC
    gs3d_app_support
    gs3d_camera_core
)
