# ---------------------------------------------------------------------------
# MCP facade core：纯逻辑（stdio/TCP 在 tools/gs3d_mcp.cpp）
#
# 只依赖 nlohmann，不依赖 control/render/app：这样 tools 目标体积小，
# 单测也不需要起 Vulkan 或网络。
# ---------------------------------------------------------------------------

add_library(gs3d_mcp_core STATIC
    McpFacade.cpp
)

target_include_directories(gs3d_mcp_core PUBLIC
    ${PROJECT_SOURCE_DIR}/include
    ${NLOHMANN_JSON_INCLUDE_DIR}
)
