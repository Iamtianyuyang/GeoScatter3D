/*
 * gs3d_mcp：把引擎控制面暴露成 MCP stdio server。
 *
 * 为什么是独立进程 + stdio：
 *   - agent host（pi / Claude 等）直接 spawn，无需在引擎里实现 HTTP/SSE；
 *   - stdout 是 MCP 通道，日志一律走 stderr；
 *   - 语义全在 C++ ActionRegistry：本程序只做 tools/* → actions/* 的转发，
 *     不做参数翻译、不做动作白名单。
 *
 * 端点发现：默认读 tmp/gs3d-control.json（引擎 control_start 写出），
 * 也可用 --endpoint <file> 或 --port <n> 指定。
 *
 * 自检模式（不依赖 MCP 客户端）：
 *   --status      验证「端点发现 → TCP 连接 → actions.list」是否走通
 *   --list-tools  把 tools/list 原样打到 stdout（JSON 数组）
 * 两者都是一次性命令：引擎没起就如实报错退出，不会回退到本地内置清单
 * （那样会变成第二份动作真相）。
 */

#include "mcp/McpFacade.hpp"

#include <nlohmann/json.hpp>

#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#include <ws2tcpip.h>
using SocketHandle = SOCKET;
inline constexpr SocketHandle kInvalidSocket = INVALID_SOCKET;
#else
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
using SocketHandle = int;
inline constexpr SocketHandle kInvalidSocket = -1;
#endif

namespace {

/*
 * 本可执行文件所在目录；失败返回空串。端点发现要按它拼路径，
 * 不能依赖 CWD（桌面 App 常由资源管理器或脚本从别处启动）。
 */
std::string executable_dir() {
#ifdef _WIN32
    char buffer[MAX_PATH] = {};
    const DWORD length = GetModuleFileNameA(nullptr, buffer, MAX_PATH);
    if (length > 0 && length < MAX_PATH) {
        return std::filesystem::path(buffer).parent_path().string();
    }
    return {};
#else
    char buffer[4096] = {};
    const ssize_t length = readlink("/proc/self/exe", buffer, sizeof(buffer) - 1);
    if (length > 0) {
        buffer[length] = '\0';
        return std::filesystem::path(buffer).parent_path().string();
    }
    return {};
#endif
}

void log_stderr(const std::string& message) {
    std::cerr << "[gs3d_mcp] " << message << '\n';
}

/// 控制面端点：从端点文件或显式端口解析出的连接参数。
struct Endpoint {
    std::string host = "127.0.0.1";
    int port = 0;
    long long pid = 0;
};

bool read_endpoint_file(
    const std::string& path,
    Endpoint& endpoint,
    gs3d::mcp::ControlEndpoint& parsed_endpoint,
    std::string& error
) {
    error.clear();
    std::ifstream in(path);
    if (!in) {
        error = "端点文件不存在或不可读: " + path;
        return false;
    }
    std::string raw((std::istreambuf_iterator<char>(in)),
                    std::istreambuf_iterator<char>());
    if (raw.empty()) {
        error = "端点文件为空: " + path;
        return false;
    }
    nlohmann::json content;
    try {
        content = nlohmann::json::parse(raw);
    } catch (const std::exception&) {
        error = "端点文件不是合法 JSON: " + path;
        return false;
    }
    std::string parse_error;
    const auto parsed = gs3d::mcp::parse_endpoint(content, parse_error);
    if (!parsed.has_value()) {
        error = parse_error + "（" + path + "）";
        return false;
    }
    endpoint.port = parsed->port;
    endpoint.pid = parsed->pid;
    parsed_endpoint = *parsed;
    return true;
}

/// 走 TCP JSON-RPC 的后端：每个请求一行、每个响应一行（与 ControlPlane 一致）。
class TcpBackend final : public gs3d::mcp::Backend {
public:
    explicit TcpBackend(Endpoint endpoint) : endpoint_(std::move(endpoint)) {
#ifdef _WIN32
        WSADATA data{};
        WSAStartup(MAKEWORD(2, 2), &data);
#endif
    }

    ~TcpBackend() override {
        disconnect();
#ifdef _WIN32
        WSACleanup();
#endif
    }

    nlohmann::json call(
        const std::string& method, const nlohmann::json& params
    ) override {
        if (!ensure_connected()) {
            throw gs3d::mcp::BackendError{
                -32000, "控制面未连接（引擎是否已开启 control_start？）"};
        }
        nlohmann::json request{
            {"jsonrpc", "2.0"},
            {"id", ++next_id_},
            {"method", method},
        };
        if (!params.is_null()) request["params"] = params;

        const std::string payload = request.dump() + "\n";
        if (::send(socket_, payload.data(), static_cast<int>(payload.size()), 0) !=
            static_cast<int>(payload.size())) {
            disconnect();
            throw gs3d::mcp::BackendError{-32000, "控制面写入失败"};
        }

        std::string line;
        if (!read_line(line)) {
            disconnect();
            throw gs3d::mcp::BackendError{-32000, "控制面读取失败"};
        }
        nlohmann::json response;
        try {
            response = nlohmann::json::parse(line);
        } catch (const std::exception&) {
            throw gs3d::mcp::BackendError{-32000, "控制面响应不是合法 JSON"};
        }
        if (response.contains("error")) {
            const auto& error = response["error"];
            throw gs3d::mcp::BackendError{
                error.value("code", -32000),
                error.value("message", std::string{"控制面错误"}),
            };
        }
        return response.contains("result") ? response["result"]
                                           : nlohmann::json(nullptr);
    }

private:
    bool ensure_connected() {
        if (socket_ != kInvalidSocket) return true;
        socket_ = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
        if (socket_ == kInvalidSocket) return false;
        sockaddr_in address{};
        address.sin_family = AF_INET;
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        address.sin_port = htons(static_cast<unsigned short>(endpoint_.port));
        if (::connect(
                socket_,
                reinterpret_cast<const sockaddr*>(&address),
                sizeof(address)) != 0) {
            disconnect();
            return false;
        }
        return true;
    }

    void disconnect() {
        if (socket_ != kInvalidSocket) {
#ifdef _WIN32
            closesocket(socket_);
#else
            close(socket_);
#endif
            socket_ = kInvalidSocket;
        }
    }

    bool read_line(std::string& out) {
        char chunk[4096];
        for (;;) {
            const auto newline = buffer_.find('\n');
            if (newline != std::string::npos) {
                out = buffer_.substr(0, newline + 1);
                buffer_.erase(0, newline + 1);
                return true;
            }
            const int received = ::recv(socket_, chunk, sizeof(chunk), 0);
            if (received <= 0) return false;
            buffer_.append(chunk, static_cast<std::size_t>(received));
        }
    }

    Endpoint endpoint_;
    SocketHandle socket_ = kInvalidSocket;
    std::string buffer_;
    int next_id_ = 0;
};

} // namespace

namespace {

int usage() {
    std::cerr
        << "用法: gs3d_mcp [--endpoint tmp/gs3d-control.json] [--port N] <模式>\n"
        << "\n"
        << "默认模式：stdio MCP server（tools/* 转发到引擎控制面 actions/*）\n"
        << "\n"
        << "一次性自检模式（不是 MCP 服务，无需客户端）：\n"
        << "  --status      验证端点发现 → TCP 连接 → actions.list 整条链\n"
        << "  --list-tools  把 tools/list 的 JSON 数组打到 stdout\n"
        << "\n"
        << "自检模式不会回退到内置动作清单：动作表只存在于引擎，\n"
        << "引擎没起时直接报错退出（避免第二份真相）。\n";
    return 2;
}

/// 把控制面调用包成「成功/失败 + 可读原因」，供自检模式用。
nlohmann::json probe_actions(gs3d::mcp::Backend& backend, std::string& error) {
    error.clear();
    try {
        return backend.call("actions.list", nullptr);
    } catch (const gs3d::mcp::BackendError& failure) {
        error = failure.message;
        return nullptr;
    } catch (const std::exception& failure) {
        error = failure.what();
        return nullptr;
    }
}

} // namespace

int main(int argc, char** argv) {
    std::string endpoint_path = "tmp/gs3d-control.json";
    bool endpoint_path_from_cli = false;
    int explicit_port = 0;
    enum class Mode { serve, status, list_tools, actions, invoke } mode =
        Mode::serve;
    std::string invoke_name;
    std::string invoke_params_json;
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--endpoint" && i + 1 < argc) {
            endpoint_path = argv[++i];
            endpoint_path_from_cli = true;
        } else if (arg == "--port" && i + 1 < argc) {
            explicit_port = std::atoi(argv[++i]);
        } else if (arg == "--status") {
            mode = Mode::status;
        } else if (arg == "--list-tools") {
            mode = Mode::list_tools;
        } else if (arg == "--actions") {
            mode = Mode::actions;
        } else if (arg == "--invoke") {
            if (i + 1 >= argc) {
                std::cerr << "gs3d_mcp: --invoke 需要动作名" << std::endl;
                return usage();
            }
            mode = Mode::invoke;
            invoke_name = argv[++i];
            // 参数 JSON 只有在不以 - 开头时才吃掉，避免吞掉下一个开关。
            if (i + 1 < argc && argv[i + 1][0] != '-') {
                invoke_params_json = argv[++i];
            }
        } else if (arg == "--help" || arg == "-h") {
            return usage();
        }
    }

    /*
     * 端点发现顺序：--endpoint → GS3D_CONTROL_ENDPOINT →
     * <本 exe 目录>/tmp/gs3d-control.json → ./tmp/gs3d-control.json。
     * 引擎写文件以它的模块目录为锚点，而 gs3d_mcp 与 Runner 同目录部署，
     * 所以从任意 CWD 都能命中；保留 ./tmp 兼容开发机上直接跑构建产物。
     */
    std::vector<std::string> candidates;
    const char* env_endpoint = std::getenv("GS3D_CONTROL_ENDPOINT");
    if (endpoint_path_from_cli) {
        candidates.push_back(endpoint_path);
    } else if (env_endpoint != nullptr && env_endpoint[0] != '\0') {
        candidates.push_back(env_endpoint);
    } else {
        const std::string dir = executable_dir();
        if (!dir.empty()) {
            candidates.push_back((std::filesystem::path(dir) / "tmp" /
                                   "gs3d-control.json").string());
        }
        candidates.push_back(endpoint_path);
    }

    Endpoint endpoint;
    gs3d::mcp::ControlEndpoint control_endpoint;
    std::string endpoint_error;
    bool endpoint_ok = false;
    /*
     * 残留端点：引擎只在 controlStop()/销毁路径上删端点文件，被强杀、或 Flutter
     * 关窗直接退进程时文件会留在原地。下次 --status 只会说「端口无人监听」，
     * 排查的人无从下手——这里拿文件里的 pid 多判一次，把原因直说。
     *
     * 但**不**因为判为残留就拒绝连接：pid 存活检查有已知假阳性窗口（进程以
     * 259=STILL_ACTIVE 退出、pid 被复用），一个本来就合法的端点不该因此被
     * 拦下。只有一起连不上的时候才把责任归给残留文件。
     */
    std::optional<std::string> stale_reason;
    if (explicit_port > 0) {
        endpoint.port = explicit_port;
        endpoint_ok = true;
    } else {
        for (const auto& candidate : candidates) {
            if (read_endpoint_file(
                    candidate, endpoint, control_endpoint, endpoint_error
            )) {
                endpoint_path = candidate;
                endpoint_ok = true;
                stale_reason =
                    gs3d::mcp::endpoint_stale_reason(control_endpoint);
                break;  // 可读的端点文件仍然照旧去试，理由见上
            }
        }
    }

    if (mode == Mode::actions || mode == Mode::invoke) {
        /*
         * CLI 传输（docs/architecture-target.md §3）：与 MCP 走完全相同的
         * actions.* 方法，只是换成人/脚本直接调用的外壳。这里不出现任何
         * 动作名、参数默认值或夹取规则——那些只在 C++ 注册表里有一份。
         */
        if (!endpoint_ok) {
            std::cout << nlohmann::json{{"ok", false},
                                        {"code", "transport"},
                                        {"error", endpoint_error},
                                        {"searched", candidates}}
                             .dump(2)
                      << std::endl << std::flush;
            return 2;
        }
        nlohmann::json params = nlohmann::json::object();
        if (!invoke_params_json.empty()) {
            try {
                params = nlohmann::json::parse(invoke_params_json);
            } catch (const std::exception& failure) {
                // 命令行上的 JSON 非法属于使用错误（2），不是动作被拒绝（1）。
                std::cout << nlohmann::json{{"ok", false},
                                            {"code", "invalid_params"},
                                            {"error",
                                             std::string("params is not valid JSON: ") +
                                                 failure.what()}}
                                 .dump(2)
                          << std::endl << std::flush;
                return 2;
            }
            if (!params.is_object()) {
                std::cout << nlohmann::json{{"ok", false},
                                            {"code", "invalid_params"},
                                            {"error", "params must be a JSON object"}}
                                 .dump(2)
                          << std::endl << std::flush;
                return 2;
            }
        }
        TcpBackend backend(endpoint);
        try {
            const nlohmann::json payload = mode == Mode::actions
                ? backend.call("actions.list", nullptr)
                : backend.call("actions.invoke",
                               nlohmann::json{{"action", invoke_name},
                                              {"params", params}});
            std::cout << payload.dump(2) << std::endl << std::flush;
            // ok 决定退出码：未知动作/非法参数/被拒绝都是 1，并在 stdout 带 code。
            return payload.value("ok", false) ? 0 : 1;
        } catch (const gs3d::mcp::BackendError& failure) {
            /*
             * 连不上时分两种：残留端点（文件里的 pid 已不存在）与真的没开控制面。
             * 前者给独立 code，脚本能直接判断“该删文件重启 App”而不是“引擎挂了”；
             * 后者保持 code=transport，不改变已有用例的期望。
             */
            nlohmann::json envelope{{"ok", false},
                                    {"code",
                                     stale_reason.has_value() ? "stale_endpoint"
                                                              : "transport"},
                                    {"error", failure.message}};
            if (stale_reason.has_value()) {
                envelope["reason"] = *stale_reason;
                envelope["endpoint_pid"] = endpoint.pid;
                envelope["endpoint_source"] = endpoint_path;
            }
            std::cout << envelope.dump(2) << std::endl << std::flush;
            return 2;
        }
    }

    if (mode != Mode::serve) {
        nlohmann::json report{{"endpoint_source", explicit_port > 0
                                                  ? "--port"
                                                  : endpoint_path}};
        if (!endpoint_ok) {
            report["reachable"] = false;
            report["error"] = endpoint_error;
            report["searched"] = candidates;
            std::cout << report.dump(2) << '\n' << std::flush;
            log_stderr(
                "未找到可用的控制面端点。请让引擎以 GS3D_CONTROL_PORT=auto 启动，"
                "或传入 --port。"
            );
            return 1;
        }
        report["port"] = endpoint.port;
        if (endpoint.pid > 0) report["endpoint_pid"] = endpoint.pid;

        TcpBackend backend(endpoint);
        std::string error;
        const nlohmann::json listed = probe_actions(backend, error);
        if (listed.is_null()) {
            report["reachable"] = false;
            report["error"] = error;
            /*
             * 连不上时分两种原因：残留端点（文件里的 pid 已不存在 → 该删文件
             * 重启 App）与控制面真的没开（→ 该设 GS3D_CONTROL_PORT）。两者处置
             * 完全不同，合并成一条“不可达”会白排查半天。
             */
            if (stale_reason.has_value()) {
                report["code"] = "stale_endpoint";
                report["reason"] = *stale_reason;
                std::cout << report.dump(2) << '\n' << std::flush;
                log_stderr("端点文件残留：" + *stale_reason + "（原始错误：" + error +
                           "）");
                return 1;
            }
            std::cout << report.dump(2) << '\n' << std::flush;
            log_stderr("控制面不可达：" + error);
            return 1;
        }
        report["reachable"] = true;
        if (stale_reason.has_value()) {
            // pid 说宿主没了但端口能连：通常是 pid 被复用。如实报出，不拦请求。
            report["warning"] = *stale_reason;
        }
        // 自检模式按服务器默认协议能力输出， operator 看到的就是 MCP 客户端
        // 实际会收到的那份清单（含 outputSchema）。
        const gs3d::mcp::Session defaults{};
        const nlohmann::json tools = gs3d::mcp::build_tools(
            backend, defaults.structured_tool_output()
        );
        report["action_count"] = tools.is_array() ? tools.size() : 0;
        report["protocol_version"] = defaults.protocol_version();

        if (mode == Mode::list_tools) {
            // 只输出工具数组本身，方便管道消费（| jq length）。
            std::cout << tools.dump(2) << '\n' << std::flush;
        } else {
            report["actions"] = listed.value("actions", nlohmann::json::array());
            std::cout << report.dump(2) << '\n' << std::flush;
        }
        return 0;
    }

    if (!endpoint_ok) {
        log_stderr(
            "未找到可用的控制面端点（" + endpoint_path +
            "）。请让引擎以 GS3D_CONTROL_PORT=auto 启动，或传入 --port；"
            "用 --status 可逐顶排查。"
        );
    } else {
        log_stderr("控制面端点: 127.0.0.1:" + std::to_string(endpoint.port));
        if (stale_reason.has_value()) {
            // stdio 模式不因为残留端点而拒绝启动（可能是 pid 复用），但必须
            // 说一声：否则 agent host 只会看到后续每个请求都转发失败。
            log_stderr("提醒：" + *stale_reason);
        }
    }

    TcpBackend backend(endpoint);
    /*
     * 会话必须跨行保持：initialize 协商出的协议版本决定后续 tools/list /
     * tools/call 能带哪些字段。每条消息新建一个 Session 会把协商结果丢掉。
     */
    gs3d::mcp::Session session{gs3d::mcp::ServerInfo{}};

    std::string line;
    while (std::getline(std::cin, line)) {
        if (line.empty()) continue;
        const auto response = session.handle_line(line, backend);
        if (response.has_value() && response->contains("result") &&
            (*response)["result"].contains("protocolVersion")) {
            log_stderr(
                "协议版本 " +
                (*response)["result"]["protocolVersion"].get<std::string>() +
                (session.negotiated_from_client()
                     ? "（按客户端请求）"
                     : "（客户端请求的版本未实现，已回退到默认）")
            );
        }
        if (!response.has_value()) continue;
        // stdout 独占 MCP 通道：每条消息一行，不掺杂其他输出。
        std::cout << response->dump() << '\n' << std::flush;
    }
    return 0;
}
