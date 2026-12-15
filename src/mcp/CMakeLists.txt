# ---------------------------------------------------------------------------
# MCP facade core：纯逻辑（stdio/TCP 在 tools/gs3d_mcp.cpp）
#
# 只依赖 command（信封 schema + 校验器）与 nlohmann，不依赖 control/render/app：
# 这样 tools 目标体积小，单测也不需要起 Vulkan 或网络。
# ---------------------------------------------------------------------------

add_library(gs3d_mcp_core STATIC
    McpFacade.cpp
)

target_include_directories(gs3d_mcp_core PUBLIC
    ${PROJECT_SOURCE_DIR}/include
    ${NLOHMANN_JSON_INCLUDE_DIR}
)

# tools/call 要按注册表声明的 result_schema 校验 structuredContent，
# 因此依赖 command（信封 schema 与校验器的唯一实现）。
target_link_libraries(gs3d_mcp_core PUBLIC
    gs3d_command
)
