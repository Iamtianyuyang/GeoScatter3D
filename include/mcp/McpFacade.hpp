#pragma once

/*
 * MCP facade 的纯逻辑核心（不依赖 socket、不依赖 Vulkan、不依赖引擎）。
 *
 * 职责边界很窄：把 MCP 的 tools/list、tools/call 翻译成控制面的
 * actions.list / actions.describe / actions.invoke，并在返回值里保留
 * 原生 ok/code —— 不做第二套命令语义（见 docs/architecture-target.md §3.1）。
 *
 * stdio 与 TCP 属于传输细节，放在 tools/gs3d_mcp.cpp，便于本文件单测。
 */

#include <nlohmann/json.hpp>

#include <optional>
#include <string>

namespace gs3d::mcp {

/// 后端：控制面调用（真实实现走 127.0.0.1 TCP JSON-RPC）。
class Backend {
public:
    virtual ~Backend() = default;

    /// 调用控制面方法，返回 JSON-RPC 的 result 字段。
    /// 控制面返回 error 或传输失败时抛 BackendError。
    virtual nlohmann::json call(
        const std::string& method,
        const nlohmann::json& params
    ) = 0;
};

struct BackendError {
    int code = -32000;
    std::string message;
};

struct ServerInfo {
    std::string name = "gs3d";
    std::string version = "1.0.0";
    /// 与 MCP 规范协商的版本；客户端请求的版本被忽略（本项目只用 tools 能力）。
    std::string protocol_version = "2024-11-05";
};

/// 从端点发现文件的内容解析连接参数（不读文件，便于单测）。
struct ControlEndpoint {
    int port = 0;
    std::string transport;
    long long pid = 0;
};

/*
 * 解析端点 JSON（引擎 control_start 写出的内容）。
 *
 * 失败时返回 nullopt 并在 error 里写可读原因。port 必须在合法区间：
 * 否则会把一个垃圾数字当端口去连，报错时完全看不出原因。
 */
[[nodiscard]] std::optional<ControlEndpoint> parse_endpoint(
    const nlohmann::json& value, std::string& error
);

/// actions.list + actions.describe → MCP tools 数组。
///
/// `inputSchema` 直接取注册表的 `params_schema`，不做二次翻译：动作 schema
/// 只有一份真相，MCP 侧改动不会与引擎漂移。没有 params_schema 的动作按空
/// object schema 处理（仍可出现，但缺少约束信息会被标记见 warnings）。
[[nodiscard]] nlohmann::json build_tools(Backend& backend);

/// 处理一行 MCP 请求。返回值非空表示需要写回一行响应（通知返回 nullopt）。
[[nodiscard]] std::optional<nlohmann::json> handle_line(
    const std::string& line,
    Backend& backend,
    const ServerInfo& info
);

} // namespace gs3d::mcp
