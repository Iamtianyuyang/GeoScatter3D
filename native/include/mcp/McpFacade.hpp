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

#include <functional>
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
    /// 客户端没给出可用版本时的回退版本（也是本服务器最完整支持的版本）。
    std::string protocol_version = "2025-06-18";
};

/// 本服务器实现到的协议版本，由新到旧。ISO 日期串字典序即时序。
[[nodiscard]] const std::vector<std::string>& supported_protocol_versions();

/// 该协议版本下是否允许 tools 使用 outputSchema / structuredContent。
[[nodiscard]] bool supports_structured_tool_output(std::string_view version);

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

/*
 * 进程是否还存在。pid <= 0 视为「没有信息」，一律返回 true：
 * 宁可说不出原因，也不能把好端端的端点文件误判成残留。
 */
[[nodiscard]] bool process_alive(long long pid);

/*
 * 端点内容是否指向已退出的宿主进程。
 *
 * 引擎只在 controlStop()/销毁路径上删端点文件；被强杀、或 Flutter 关窗直接
 * 退进程时，文件会留在原地。此时只报「端口无人监听」，人要翻很久才能定位到
 * 是残留文件，所以拿文件里的 pid 再确定一次。
 *
 * 返回 nullopt 表示可用；否则返回可读原因。`alive` 由调用方注入以便单测
 * （不依赖真实进程表）；默认重载走真实现。
 */
[[nodiscard]] std::optional<std::string> endpoint_stale_reason(
    const ControlEndpoint& endpoint,
    const std::function<bool(long long)>& alive
);
[[nodiscard]] std::optional<std::string> endpoint_stale_reason(
    const ControlEndpoint& endpoint
);

/// actions.list + actions.describe → MCP tools 数组。
///
/// `inputSchema` 直接取注册表的 `params_schema`，不做二次翻译：动作 schema
/// 只有一份真相，MCP 侧改动不会与引擎漂移。没有 params_schema 的动作按空
/// object schema 处理（仍可出现，但缺少约束信息会被标记见 warnings）。
/// include_output_schema 由会话协商结果决定：只有支持结构化输出的协议版本
/// 才带 outputSchema（与 tools/call 的 structuredContent 成对出现）。
[[nodiscard]] nlohmann::json build_tools(
    Backend& backend, bool include_output_schema = false
);

/// 无状态便捷入口：每次调用新建会话，因此不保留协商结果。需要跨行保持
/// 协议版本时用 Session。
[[nodiscard]] std::optional<nlohmann::json> handle_line(
    const std::string& line,
    Backend& backend,
    const ServerInfo& info
);

/*
 * 一次 stdio 会话。
 *
 * 协议版本必须得“记住”：initialize 里协商出的结果决定了后续 tools/list
 * 能不能带 outputSchema、tools/call 能不能带 structuredContent。用一个
 * 无状态的 handle_line 无法表达这件事，否则要么永远按最新版本输出（对旧
 * 客户端不合规），要么靠客户端每条消息重复议价。
 */
class Session {
public:
    explicit Session(ServerInfo info = {});

    /// 非空则需要写回一行；通知返回 nullopt。
    [[nodiscard]] std::optional<nlohmann::json> handle_line(
        const std::string& line, Backend& backend
    );

    /// 当前协商出的协议版本（initialize 前为默认版本）。
    [[nodiscard]] const std::string& protocol_version() const noexcept {
        return negotiated_;
    }

    /// 协商结果是否来自客户端请求（false = 客户端版本不认识，已回退）。
    [[nodiscard]] bool negotiated_from_client() const noexcept {
        return client_version_matched_;
    }

    [[nodiscard]] bool structured_tool_output() const {
        return supports_structured_tool_output(negotiated_);
    }

private:
    ServerInfo info_;
    std::string negotiated_;
    bool client_version_matched_ = false;
};

} // namespace gs3d::mcp
