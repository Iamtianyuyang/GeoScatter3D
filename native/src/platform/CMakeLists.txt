# ---------------------------------------------------------------------------
# Platform Subsystem: OS, CPU, and Memory-Mapped Files
# ---------------------------------------------------------------------------

add_library(gs3d_platform STATIC
    CpuInfo.cpp
    MemoryMappedFile.cpp
)

target_include_directories(gs3d_platform PUBLIC
    ${GS3D_INCLUDE_DIR}
)

target_link_libraries(gs3d_platform PUBLIC
    Threads::Threads
)
