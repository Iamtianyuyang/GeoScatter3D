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
 */

#include "mcp/McpFacade.hpp"

#include <nlohmann/json.hpp>

#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <memory>
#include <string>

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

void log_stderr(const std::string& message) {
    std::cerr << "[gs3d_mcp] " << message << '\n';
}

/// 控制面端点：从端点文件或显式端口解析出的连接参数。
struct Endpoint {
    std::string host = "127.0.0.1";
    int port = 0;
};

bool read_endpoint_file(const std::string& path, Endpoint& endpoint) {
    std::ifstream in(path);
    if (!in) return false;
    std::string raw((std::istreambuf_iterator<char>(in)),
                    std::istreambuf_iterator<char>());
    if (raw.empty()) return false;
    nlohmann::json parsed;
    try {
        parsed = nlohmann::json::parse(raw);
    } catch (const std::exception&) {
        log_stderr("端点文件不是合法 JSON: " + path);
        return false;
    }
    if (!parsed.is_object() || !parsed.contains("port")) return false;
    endpoint.port = parsed.value("port", 0);
    return endpoint.port > 0;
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

int main(int argc, char** argv) {
    std::string endpoint_path = "tmp/gs3d-control.json";
    int explicit_port = 0;
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        if (arg == "--endpoint" && i + 1 < argc) {
            endpoint_path = argv[++i];
        } else if (arg == "--port" && i + 1 < argc) {
            explicit_port = std::atoi(argv[++i]);
        } else if (arg == "--help" || arg == "-h") {
            std::cerr
                << "用法: gs3d_mcp [--endpoint tmp/gs3d-control.json] [--port N]\n"
                   "stdio MCP server：tools/* 转发到引擎控制面 actions/*。\n";
            return 0;
        }
    }

    Endpoint endpoint;
    if (explicit_port > 0) {
        endpoint.port = explicit_port;
    } else if (!read_endpoint_file(endpoint_path, endpoint)) {
        log_stderr(
            "未找到可用的控制面端点（" + endpoint_path +
            "）。请让引擎以 GS3D_CONTROL_PORT=auto 启动，或传入 --port。"
        );
    } else {
        log_stderr("控制面端点: 127.0.0.1:" + std::to_string(endpoint.port));
    }

    TcpBackend backend(endpoint);
    const gs3d::mcp::ServerInfo info;

    std::string line;
    while (std::getline(std::cin, line)) {
        if (line.empty()) continue;
        const auto response = gs3d::mcp::handle_line(line, backend, info);
        if (!response.has_value()) continue;
        // stdout 独占 MCP 通道：每条消息一行，不掺杂其他输出。
        std::cout << response->dump() << '\n' << std::flush;
    }
    return 0;
}
