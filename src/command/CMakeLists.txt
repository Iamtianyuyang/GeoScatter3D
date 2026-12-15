# ---------------------------------------------------------------------------
# Command Subsystem: 单一语义命令层（ActionRegistry）
#
# 不依赖 render/app：注册表只持有回调，具体动作由宿主进程注册。
# 这样 FFI、TCP 控制面、MCP 与 CLI 都能复用同一份语义，而本库保持可单测。
# ---------------------------------------------------------------------------

add_library(gs3d_command STATIC
    ActionRegistry.cpp
)

target_include_directories(gs3d_command PUBLIC
    ${PROJECT_SOURCE_DIR}/include
    ${NLOHMANN_JSON_INCLUDE_DIR}
)
