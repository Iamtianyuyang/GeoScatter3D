#include "mcp/McpFacade.hpp"

#include "command/ActionRegistry.hpp"

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#else
#include <cerrno>
#include <csignal>
#include <sys/types.h>
#endif

#include <algorithm>
#include <string>
#include <utility>
#include <vector>

namespace gs3d::mcp {

const std::vector<std::string>& supported_protocol_versions() {
    // 由新到旧；ISO 日期串字典序即时序。只实现到 tools 能力，所以列表很短。
    static const std::vector<std::string> versions = {
        "2025-06-18", "2025-03-26", "2024-11-05"};
    return versions;
}

bool supports_structured_tool_output(const std::string_view version) {
    // outputSchema / structuredContent 自 2025-06-18 起才进规范。
    return version >= "2025-06-18";
}

namespace {

constexpr int kParseError = -32700;
constexpr int kInvalidRequest = -32600;
constexpr int kMethodNotFound = -32601;
constexpr int kInvalidParams = -32602;
constexpr int kInternalError = -32603;

nlohmann::json ok_response(const nlohmann::json& id, nlohmann::json result) {
    return {
        {"jsonrpc", "2.0"},
        {"id", id},
        {"result", std::move(result)},
    };
}

nlohmann::json error_response(
    const nlohmann::json& id, int code, const std::string& message) {
    return {
        {"jsonrpc", "2.0"},
        {"id", id},
        {"error", {{"code", code}, {"message", message}}},
    };
}

/// 取动作的 result_schema（信封 schema）；取不到时返回 null。
nlohmann::json describe_result_schema(Backend& backend, const std::string& name) {
    try {
        const nlohmann::json described = backend.call(
            "actions.describe", nlohmann::json{{"action", name}}
        );
        if (described.is_object() && described.contains("action") &&
            described["action"].is_object() &&
            described["action"].contains("result_schema") &&
            described["action"]["result_schema"].is_object()) {
            return described["action"]["result_schema"];
        }
    } catch (const BackendError&) {
        // 没有 schema 时只是不输出 structuredContent，不该让调用本身失败。
    }
    return nullptr;
}

nlohmann::json call_tool(
    Backend& backend, const nlohmann::json& params, bool include_structured
) {
    if (!params.is_object() || !params.contains("name") ||
        !params["name"].is_string()) {
        throw BackendError{kInvalidParams, "tools/call requires a string \"name\""};
    }
    const std::string name = params["name"].get<std::string>();
    nlohmann::json arguments = nlohmann::json::object();
    if (params.contains("arguments")) {
        arguments = params["arguments"];
        if (!arguments.is_object() && !arguments.is_null()) {
            throw BackendError{
                kInvalidParams, "tools/call \"arguments\" must be an object"};
        }
    }
    if (arguments.is_null()) arguments = nlohmann::json::object();

    nlohmann::json envelope = backend.call(
        "actions.invoke",
        nlohmann::json{{"action", name}, {"params", arguments}}
    );

    // 保留原生的 ok/code/state：MCP 只负责包装，不重写成功语义。
    const bool ok = envelope.is_object() && envelope.value("ok", false);
    nlohmann::json content = nlohmann::json::array();
    content.push_back({{"type", "text"}, {"text", envelope.dump()}});

    /*
     * structuredContent 按声明的 result_schema 校验后才返回。
     * 不匹配说明引擎侧 handler 与 schema 漂移了——这是契约违规，必须显式
     * 报错（isError + 结构化原因），而不是把一个不符合自己声明的结构喂给
     * 客户端：客户端正是要靠 outputSchema 生成类型化的。
     */
    nlohmann::json structured = nullptr;
    bool schema_violation = false;
    if (include_structured) {
        const nlohmann::json result_schema =
            describe_result_schema(backend, name);
        if (result_schema.is_object() && envelope.is_object()) {
            const auto drift = command::validate_envelope_state(
                result_schema,
                envelope.contains("state") ? envelope["state"]
                                           : nlohmann::json(nullptr)
            );
            if (drift.has_value()) {
                schema_violation = true;
                content.push_back({
                    {"type", "text"},
                    {"text",
                     "result_schema violation for " + name + ": " + *drift},
                });
            } else {
                structured = envelope;
            }
        }
    }

    nlohmann::json result{
        {"content", std::move(content)},
        {"isError", !ok || schema_violation},
    };
    if (!structured.is_null()) {
        result["structuredContent"] = std::move(structured);
    }
    return result;
}

} // namespace

std::optional<ControlEndpoint> parse_endpoint(
    const nlohmann::json& value, std::string& error
) {
    if (!value.is_object()) {
        error = "端点内容不是 JSON 对象";
        return std::nullopt;
    }
    if (!value.contains("port") || !value["port"].is_number_integer()) {
        error = "端点缺少整数 port 字段";
        return std::nullopt;
    }
    ControlEndpoint endpoint;
    endpoint.port = value["port"].get<int>();
    if (value.contains("transport") && value["transport"].is_string()) {
        endpoint.transport = value["transport"].get<std::string>();
    }
    if (value.contains("pid") && value["pid"].is_number_integer()) {
        endpoint.pid = value["pid"].get<long long>();
    }
    if (endpoint.port <= 0 || endpoint.port > 65535) {
        error = "端点 port 超出范围: " + std::to_string(endpoint.port);
        return std::nullopt;
    }
    return endpoint;
}

bool process_alive(const long long pid) {
    // 没有 pid 信息时不算死：误判可用端点为残留的代价比漏报大得多。
    if (pid <= 0) return true;
#ifdef _WIN32
    HANDLE handle = OpenProcess(
        PROCESS_QUERY_LIMITED_INFORMATION, FALSE, static_cast<DWORD>(pid)
    );
    if (handle == nullptr) {
        // 拒绝访问恰恰说明进程存在（只是没权限查，比如对方以管理员运行）。
        return GetLastError() == ERROR_ACCESS_DENIED;
    }
    bool alive = true;
    DWORD exit_code = 0;
    // 已知局限：活进程若恰好以 259（STILL_ACTIVE）为退出码会误判。这里
    // 只用于给排障提供线索，不拿它做安全判定。
    if (GetExitCodeProcess(handle, &exit_code) != 0 &&
        exit_code != STILL_ACTIVE) {
        alive = false;
    }
    CloseHandle(handle);
    return alive;
#else
    // 信号 0 只做存在性与权限检查，不会真发送信号。
    if (::kill(static_cast<pid_t>(pid), 0) == 0) return true;
    return errno == EPERM;  // 进程存在但不属于当前用户
#endif
}

std::optional<std::string> endpoint_stale_reason(
    const ControlEndpoint& endpoint,
    const std::function<bool(long long)>& alive
) {
    if (endpoint.pid <= 0) return std::nullopt;  // 无 pid 字段：不下结论
    if (alive(endpoint.pid)) return std::nullopt;
    return "端点文件由已退出的进程写入（pid " +
           std::to_string(endpoint.pid) + " 已不存在），属残留：" +
           "删掉端点文件后重启 App，或用 --port 直接指定端口";
}

std::optional<std::string> endpoint_stale_reason(
    const ControlEndpoint& endpoint
) {
    return endpoint_stale_reason(endpoint, &process_alive);
}

nlohmann::json build_tools(Backend& backend, bool include_output_schema) {
    nlohmann::json tools = nlohmann::json::array();
    const nlohmann::json listed = backend.call("actions.list", nullptr);
    if (!listed.is_object() || !listed.contains("actions") ||
        !listed["actions"].is_array()) {
        return tools;
    }
    for (const auto& action : listed["actions"]) {
        if (!action.is_object() || !action.contains("name")) continue;
        const std::string name = action.value("name", std::string{});
        if (name.empty()) continue;

        nlohmann::json tool{
            {"name", name},
            {"description", action.value("summary", std::string{})},
        };
        nlohmann::json described;
        try {
            described = backend.call(
                "actions.describe", nlohmann::json{{"action", name}}
            );
        } catch (const BackendError&) {
            described = nullptr;
        }
        nlohmann::json schema = nlohmann::json{{"type", "object"}};
        if (described.is_object() && described.contains("action") &&
            described["action"].is_object()) {
            const auto& spec = described["action"];
            if (spec.contains("params_schema") &&
                spec["params_schema"].is_object()) {
                schema = spec["params_schema"];
            }
            if (tool["description"].get<std::string>().empty() &&
                spec.contains("summary")) {
                tool["description"] = spec["summary"];
            }
        }
        tool["inputSchema"] = std::move(schema);
        // outputSchema 直接复用注册表的 result_schema：同一份声明，
        // 不做任何翻译或裁剪，否则两边一定会漂。
        if (include_output_schema && described.is_object() &&
            described.contains("action") &&
            described["action"].is_object() &&
            described["action"].contains("result_schema")) {
            tool["outputSchema"] = described["action"]["result_schema"];
        }
        tools.push_back(std::move(tool));
    }
    return tools;
}

Session::Session(ServerInfo info)
    : info_(std::move(info)), negotiated_(info_.protocol_version) {}

std::optional<nlohmann::json> Session::handle_line(
    const std::string& line, Backend& backend) {
    nlohmann::json request;
    try {
        request = nlohmann::json::parse(line);
    } catch (const std::exception&) {
        return error_response(nullptr, kParseError, "invalid JSON payload");
    }
    if (!request.is_object()) {
        return error_response(nullptr, kInvalidRequest, "request must be an object");
    }

    const bool notification = !request.contains("id");
    const nlohmann::json id =
        request.contains("id") ? request["id"] : nlohmann::json(nullptr);
    const std::string method = request.value("method", std::string{});
    const nlohmann::json params =
        request.contains("params") ? request["params"] : nlohmann::json(nullptr);

    if (notification) {
        // notifications/initialized 等通知不需要响应；未知通知也不报错。
        return std::nullopt;
    }

    if (method == "initialize") {
        /*
         * 版本协商：客户端请求的版本若被实现，就原样回显（规范要求服务器
         * 选一个自己支持的版本）；不认识时回退到默认版本并记下来，
         * 让调用方能区分"按你要的协议在跑"和"被迫降级"。
         * 协商结果不是装饰：它决定 tools 能否带 outputSchema/structuredContent。
         */
        client_version_matched_ = false;
        if (params.is_object() && params.contains("protocolVersion") &&
            params["protocolVersion"].is_string()) {
            const std::string requested =
                params["protocolVersion"].get<std::string>();
            const auto& supported = supported_protocol_versions();
            if (std::find(supported.begin(), supported.end(), requested) !=
                supported.end()) {
                negotiated_ = requested;
                client_version_matched_ = true;
            }
        }
        return ok_response(
            id,
            {
                {"protocolVersion", negotiated_},
                {"capabilities", {{"tools", {{"listChanged", false}}}}},
                {"serverInfo", {{"name", info_.name},
                                {"version", info_.version}}},
            }
        );
    }
    if (method == "ping") {
        return ok_response(id, nlohmann::json::object());
    }
    if (method == "tools/list") {
        return ok_response(
            id, {{"tools", build_tools(backend, structured_tool_output())}}
        );
    }
    if (method == "tools/call") {
        try {
            return ok_response(
                id, call_tool(backend, params, structured_tool_output())
            );
        } catch (const BackendError& error) {
            return error_response(id, error.code, error.message);
        }
    }
    return error_response(id, kMethodNotFound, "method not found: " + method);
}

std::optional<nlohmann::json> handle_line(
    const std::string& line, Backend& backend, const ServerInfo& info) {
    // 无状态便捷入口：不保留协商结果（tools/call 需要会话时请直接用 Session）。
    return Session(info).handle_line(line, backend);
}

} // namespace gs3d::mcp
