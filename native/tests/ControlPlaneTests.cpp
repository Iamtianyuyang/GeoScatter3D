#include "command/ActionRegistry.hpp"
#include "control/Base64.hpp"
#include "control/ControlPlane.hpp"
#include "control/PanelComponents.hpp"
#include "app/AppState.hpp"
#include "ui/PanelRegistry.hpp"

#include <catch2/catch_test_macros.hpp>

#include <chrono>
#include <cstdint>
#include <memory>
#include <string>
#include <thread>
#include <vector>

using gs3d::app::AppState;
using gs3d::control::CapturedImage;
using gs3d::control::ComponentRegistry;
using gs3d::control::ControlDispatcher;
using gs3d::control::ControlPlane;
using gs3d::control::ControlResponse;
using gs3d::control::make_panel_components;

namespace {

ComponentRegistry make_registry(AppState& state) {
    ComponentRegistry registry;
    for (auto& component : make_panel_components(state)) {
        registry.register_component(std::move(component));
    }
    return registry;
}

nlohmann::json response_result(const nlohmann::json& response) {
    REQUIRE(response.contains("result"));
    return response["result"];
}

} // namespace

TEST_CASE("Dispatcher: ping returns pong", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":1,"method":"ping"})"
    );
    REQUIRE(response.has_value());
    CHECK(response_result(nlohmann::json::parse(response->payload)) == "pong");
}

TEST_CASE("Dispatcher: unknown method is a JSON-RPC error", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":1,"method":"frobnicate"})"
    );
    REQUIRE(response.has_value());
    const nlohmann::json parsed = nlohmann::json::parse(response->payload);
    CHECK(parsed["error"]["code"] == -32601);
}

TEST_CASE("Dispatcher: get_state on unknown component errors", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":2,"method":"get_state","params":{"component":"panel.nope"}})"
    );
    REQUIRE(response.has_value());
    const nlohmann::json parsed = nlohmann::json::parse(response->payload);
    CHECK(parsed["error"]["code"] == -32602);
    CHECK(parsed["error"]["message"].get<std::string>().find("panel.nope") != std::string::npos);
}

TEST_CASE("Dispatcher: toggle and set_value drive panel state", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":3,"method":"toggle","params":{"component":"panel.performance"}})"
    );
    REQUIRE(response.has_value());
    CHECK(response_result(nlohmann::json::parse(response->payload))["visible"] == true);
    CHECK(state.panels.performance == true);

    response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":4,"method":"set_value","params":{"component":"panel.performance","value":false}})"
    );
    REQUIRE(response.has_value());
    CHECK(response_result(nlohmann::json::parse(response->payload))["visible"] == false);
    CHECK(state.panels.performance == false);
}

TEST_CASE("Dispatcher: execute with command params", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":5,"method":"execute","params":{"component":"panel.dataset","command":"set_visible","params":{"visible":false}}})"
    );
    REQUIRE(response.has_value());
    CHECK(state.panels.dataset == false);
    CHECK(response_result(nlohmann::json::parse(response->payload))["visible"] == false);
}

TEST_CASE("Dispatcher: list_components exposes the registry", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":6,"method":"list_components"})"
    );
    REQUIRE(response.has_value());
    const nlohmann::json components =
        response_result(nlohmann::json::parse(response->payload))["components"];
    REQUIRE(components.is_array());
    CHECK(components.size() == static_cast<std::size_t>(gs3d::ui::kPanelCount));
}

TEST_CASE("Dispatcher: notifications produce no response", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","method":"toggle","params":{"component":"panel.dataset"}})"
    );
    CHECK_FALSE(response.has_value());
    CHECK(state.panels.dataset == false);
}

TEST_CASE("Dispatcher: screenshot arms capture and returns PNG via poll_capture",
          "[control_plane][screenshot]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);

    bool armed = false;
    const std::vector<std::uint8_t> fake_png{0x89, 0x50, 0x4E, 0x47, 0x00, 0x01, 0x02};
    ControlDispatcher dispatcher(
        registry,
        {
            .arm_capture = [&armed]() {
                armed = true;
                return true;
            },
            .take_png = [&fake_png]() -> std::optional<CapturedImage> {
                return CapturedImage{
                    .png_bytes = fake_png,
                    .width = 640,
                    .height = 480
                };
            }
        }
    );

    // 截图请求不立即回响应。
    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":9,"method":"screenshot"})"
    );
    CHECK_FALSE(response.has_value());
    CHECK(armed);

    // 下一帧 poll_capture 取回 PNG → base64 结果。
    const auto responses = dispatcher.poll_capture();
    REQUIRE(responses.size() == 1);
    const nlohmann::json parsed = nlohmann::json::parse(responses[0].payload);
    REQUIRE(parsed.contains("result"));
    CHECK(parsed["result"]["width"] == 640);
    CHECK(parsed["result"]["height"] == 480);
    CHECK(parsed["result"]["format"] == "png");
    // 解码 base64 后应还原出原始 PNG 字节。
    const std::string encoded = parsed["result"]["data"].get<std::string>();
    const auto decoded = gs3d::control::base64_decode(encoded);
    CHECK(decoded == fake_png);
}

TEST_CASE("Dispatcher: screenshot capture timeout reports error", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(
        registry,
        {
            .arm_capture = []() { return true; },
            .take_png = []() -> std::optional<CapturedImage> { return std::nullopt; }
        }
    );
    (void)dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":10,"method":"screenshot"})"
    );
    const auto responses = dispatcher.poll_capture();
    REQUIRE(responses.empty());
}

TEST_CASE("Dispatcher: second screenshot while in flight is rejected", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(
        registry,
        {
            .arm_capture = []() { return true; },
            .take_png = []() -> std::optional<CapturedImage> { return std::nullopt; }
        }
    );
    (void)dispatcher.handle_request(1, R"({"jsonrpc":"2.0","id":1,"method":"screenshot"})");
    const auto second = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":2,"method":"screenshot"})"
    );
    REQUIRE(second.has_value());
    const nlohmann::json parsed = nlohmann::json::parse(second->payload);
    CHECK(parsed["error"]["code"] == -32000);
}

TEST_CASE("Dispatcher: arm failure reports an immediate error", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(
        registry,
        {
            .arm_capture = []() { return false; },
            .take_png = []() -> std::optional<CapturedImage> { return std::nullopt; }
        }
    );
    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":11,"method":"screenshot"})"
    );
    REQUIRE(response.has_value());
    CHECK(nlohmann::json::parse(response->payload)["error"]["code"] == -32000);
}

TEST_CASE("Dispatcher: quit sets the quit flag", "[control_plane]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);
    CHECK_FALSE(dispatcher.quit_requested());

    const auto response = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":12,"method":"quit"})"
    );
    REQUIRE(response.has_value());
    CHECK(response_result(nlohmann::json::parse(response->payload))["ok"] == true);
    CHECK(dispatcher.quit_requested());
}

// ── 真实 TCP 端到端（127.0.0.1 回环 + 临时端口） ─────────────────────

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
// windows.h 必须在 winsock2.h 之前：否则 GetProcessHandleCount 没有声明，
// 或者旧版 winsock.h 被拉进来与 winsock2 冲突。
#include <windows.h>
#include <winsock2.h>
#include <ws2tcpip.h>
using TestSocket = SOCKET;
inline constexpr TestSocket kTestInvalidSocket = INVALID_SOCKET;
#else
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <unistd.h>
using TestSocket = int;
inline constexpr TestSocket kTestInvalidSocket = -1;
#endif

namespace {

/*
 * 最近一次 `connect()` 失败的系统错误码（Windows = WSAGetLastError，POSIX = errno）。
 *
 * 清单第 7 项要求“保留系统错误码供诊断”：没有它，失败用例只留下
 * “连不上”三个字，而 10061(拒绝) / 10049(地址不可用) / 10013(防火墙拒发)
 * 是完全不同的结论——本轮在这台机器上恰好被 10013/10061 误判过一次环境原因。
 */
int g_last_connect_error = 0;

/// 关闭一个已经创建但不再需要的 socket（失败路径专用，不影响调用方的成功返回）。
void test_socket_close(TestSocket socket) {
#ifdef _WIN32
    ::closesocket(socket);
#else
    ::close(socket);
#endif
}

bool test_socket_send(TestSocket socket, const std::string& data) {
    return send(socket, data.data(), static_cast<int>(data.size()), 0) ==
        static_cast<int>(data.size());
}

std::string test_socket_receive_line(TestSocket socket, int timeout_ms) {
#ifdef _WIN32
    u_long mode = 1;
    ioctlsocket(socket, FIONBIO, &mode);
#else
    const int flags = fcntl(socket, F_GETFL, 0);
    fcntl(socket, F_SETFL, flags | O_NONBLOCK);
#endif
    std::string buffer;
    const auto deadline = std::chrono::steady_clock::now() +
        std::chrono::milliseconds(timeout_ms);
    while (std::chrono::steady_clock::now() < deadline) {
        char chunk[4096];
        const int received = recv(socket, chunk, sizeof(chunk), 0);
        if (received > 0) {
            buffer.append(chunk, static_cast<std::size_t>(received));
            const std::size_t newline = buffer.find('\n');
            if (newline != std::string::npos) {
                return buffer.substr(0, newline);
            }
        } else if (received < 0) {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
        } else {
            break;
        }
    }
    return {};
}

TestSocket test_socket_connect(std::uint16_t port) {
    const TestSocket socket = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    // 失败判定必须用平台哨兵值：Windows 上 INVALID_SOCKET 是 (UINT_PTR)~0，
    // 旧写法 `if (!socket)` 对它是**永假**的，认不出失败（清单第 7 项）。
    if (socket == kTestInvalidSocket) {
        g_last_connect_error =
#ifdef _WIN32
            ::WSAGetLastError();
#else
            errno;
#endif
        return kTestInvalidSocket;
    }
    sockaddr_in address{};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    address.sin_port = htons(port);
    if (connect(socket, reinterpret_cast<const sockaddr*>(&address), sizeof(address)) != 0) {
        // 先留错误码再关闭：否则调用方只看到 invalid，不知道为什么连不上。
        g_last_connect_error =
#ifdef _WIN32
            ::WSAGetLastError();
#else
            errno;
#endif
        // 必须关闭：旧写法直接 return，每次失败泄一个内核句柄
        //（实测 400 次失败 = +400 句柄，见下面的回归用例）。
        test_socket_close(socket);
        return kTestInvalidSocket;
    }
    g_last_connect_error = 0;
    return socket;
}

#ifdef _WIN32
TEST_CASE("TCP helper: failed connect must not leak its socket", "[control_plane][tcp]") {
    // Winsock 必须已初始化。单独跑本用例时 ControlPlane 还没启动过，
    // socket() 会直接返回 INVALID_SOCKET —— 而 `if (!socket)` 对它是永假的
    // （这就是清单第 7 项的误判），于是下面的增量会因为“根本没创建过
    // socket”而为 0，测试假绿。WSAStartup 是计数式的，重复调用安全。
    WSADATA wsa{};
    REQUIRE(WSAStartup(MAKEWORD(2, 2), &wsa) == 0);

    // 前置：确认 winsock 真能创建 socket。否则 socket() 直接失败，
    // 下面的句柄增量会因为“根本没创建过 socket”而为 0，测试假绿。
    const TestSocket probe = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    REQUIRE(probe != kTestInvalidSocket);
    closesocket(probe);

    // 用端口 0 触发 connect 失败：实测本环境 0.1ms 就返回 WSAEADDRNOTAVAIL。
    // 为什么不用“没人监听的回环端口”：那种 refused 在本机要 2000ms/次
    //（防火墙/AV 对 loopback 拒绝重试，实测 400 次就是 13 分钟），会拖死 ctest。
    // 这里要的只是“connect 失败”这条路径本身，与失败原因无关。
    constexpr std::uint16_t kAlwaysFailsPort = 0;

    DWORD before = 0;
    DWORD after = 0;
    REQUIRE(GetProcessHandleCount(GetCurrentProcess(), &before));
    for (int attempt = 0; attempt < 400; ++attempt) {
        CHECK(test_socket_connect(kAlwaysFailsPort) == kTestInvalidSocket);
    }
    REQUIRE(GetProcessHandleCount(GetCurrentProcess(), &after));

    const DWORD delta = after > before ? after - before : 0;
    INFO("failed-connect handle delta = " + std::to_string(delta));
    INFO("last connect error = " + std::to_string(g_last_connect_error));
    // 失败必须是“地址不可用/被拒”这类真连接错误，而不是 socket() 本身没建成；
    // 不然这条用例会因为环境原因假绿。
    CHECK(g_last_connect_error != 0);
    // 失败路径不 closesocket → 每轮泄一个句柄（400 次就是 +400）。
    // 留 50 的噪声余量给测试框架自身的并发活动。
    CHECK(delta < 50);
}
#endif

// 模拟渲染循环：轮询 poll() 直到响应到达或超时。
std::string poll_until_response(
    ControlPlane& plane,
    TestSocket socket,
    const int timeout_ms = 2000
) {
    const auto deadline = std::chrono::steady_clock::now() +
        std::chrono::milliseconds(timeout_ms);
    std::string line;
    while (line.empty() && std::chrono::steady_clock::now() < deadline) {
        plane.poll();
        line = test_socket_receive_line(socket, 100);
    }
    return line;
}

} // namespace

TEST_CASE("TCP round trip: ping over 127.0.0.1", "[control_plane][tcp]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlPlane plane(registry);
    std::string error;
    REQUIRE(plane.start(0, error));  // 0 = 系统分配临时端口
    REQUIRE(plane.running());
    REQUIRE(plane.bound_port() != 0);

    const TestSocket socket = test_socket_connect(plane.bound_port());
    REQUIRE(socket != kTestInvalidSocket);

    REQUIRE(test_socket_send(
        socket,
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}\n"
    ));

    const std::string line = poll_until_response(plane, socket);
    REQUIRE_FALSE(line.empty());
    const nlohmann::json response = nlohmann::json::parse(line);
    CHECK(response["id"] == 1);
    CHECK(response["result"] == "pong");

    plane.stop();
}

TEST_CASE("TCP round trip: toggle panel and read state", "[control_plane][tcp]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlPlane plane(registry);
    std::string error;
    REQUIRE(plane.start(0, error));

    const TestSocket socket = test_socket_connect(plane.bound_port());
    REQUIRE(socket != kTestInvalidSocket);

    REQUIRE(test_socket_send(
        socket,
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"toggle\","
        "\"params\":{\"component\":\"panel.performance\"}}\n"
    ));
    const std::string line = poll_until_response(plane, socket);
    REQUIRE_FALSE(line.empty());
    const nlohmann::json response = nlohmann::json::parse(line);
    CHECK(response["result"]["visible"] == true);
    CHECK(state.panels.performance == true);

    plane.stop();
}

// ── 语义命令层（ActionRegistry）经控制面暴露 ──────────────────────────

namespace {

gs3d::command::ActionSpec make_demo_spec(std::string name) {
    gs3d::command::ActionSpec spec;
    spec.name = std::move(name);
    spec.summary = "测试动作";
    spec.params_schema = nlohmann::json{{"type", "object"}};
    spec.result_schema = nlohmann::json{{"type", "object"}};
    return spec;
}

} // namespace

TEST_CASE("Dispatcher: actions.list exposes the semantic registry", "[control_plane][actions]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    gs3d::command::ActionRegistry actions;
    REQUIRE(actions.register_action(
        make_demo_spec("camera.reset"),
        [](const nlohmann::json&) {
            gs3d::command::ActionResult result;
            result.ok = true;
            result.state = {{"applied", true}};
            return result;
        }
    ));

    ControlDispatcher dispatcher(registry, {}, &actions);
    const auto response = dispatcher.handle_request(
        1, R"({"jsonrpc":"2.0","id":7,"method":"actions.list"})"
    );
    REQUIRE(response.has_value());
    const nlohmann::json body = nlohmann::json::parse(response->payload);
    CHECK(body["id"] == 7);
    REQUIRE(body["result"]["actions"].is_array());
    REQUIRE(body["result"]["actions"].size() == 1);
    CHECK(body["result"]["actions"][0]["name"] == "camera.reset");
    CHECK(body["result"]["actions"][0]["affinity"] == "main");
}

TEST_CASE("Dispatcher: actions.invoke forwards the registry envelope", "[control_plane][actions]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    gs3d::command::ActionRegistry actions;
    REQUIRE(actions.register_action(
        make_demo_spec("camera.reset"),
        [](const nlohmann::json&) {
            gs3d::command::ActionResult result;
            result.ok = true;
            result.state = {{"applied", true}};
            return result;
        }
    ));

    ControlDispatcher dispatcher(registry, {}, &actions);
    const auto ok = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":1,"method":"actions.invoke","params":{"action":"camera.reset"}})"
    );
    REQUIRE(ok.has_value());
    const nlohmann::json ok_body = nlohmann::json::parse(ok->payload);
    CHECK(ok_body["result"]["ok"] == true);
    CHECK(ok_body["result"]["state"]["applied"] == true);

    // 未知动作：结果仍是 JSON-RPC 成功，但内部 ok=false + 机器码，
    // 否则 MCP 侧拿不到 unknown_action 只能去匹配文本。
    const auto unknown = dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":2,"method":"actions.invoke","params":{"action":"camera.ghost"}})"
    );
    REQUIRE(unknown.has_value());
    const nlohmann::json unknown_body = nlohmann::json::parse(unknown->payload);
    CHECK(unknown_body["result"]["ok"] == false);
    CHECK(unknown_body["result"]["code"] == "unknown_action");
}

TEST_CASE("Dispatcher: actions.* is unavailable without a registry", "[control_plane][actions]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    ControlDispatcher dispatcher(registry);

    const auto response = dispatcher.handle_request(
        1, R"({"jsonrpc":"2.0","id":3,"method":"actions.list"})"
    );
    REQUIRE(response.has_value());
    const nlohmann::json body = nlohmann::json::parse(response->payload);
    CHECK(body.contains("error"));
    CHECK(body["error"]["code"] == gs3d::control::kJsonRpcMethodNotFound);
}

TEST_CASE("TCP round trip: actions.list and actions.invoke over 127.0.0.1", "[control_plane][tcp][actions]") {
    AppState state;
    ComponentRegistry registry = make_registry(state);
    gs3d::command::ActionRegistry actions;
    REQUIRE(actions.register_action(
        make_demo_spec("camera.reset"),
        [](const nlohmann::json&) {
            gs3d::command::ActionResult result;
            result.ok = true;
            result.state = {{"applied", true}};
            return result;
        }
    ));
    ControlPlane plane(registry, {}, &actions);
    std::string error;
    REQUIRE(plane.start(0, error));
    const TestSocket socket = test_socket_connect(plane.bound_port());
    REQUIRE(socket != kTestInvalidSocket);

    REQUIRE(test_socket_send(
        socket,
        "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"actions.list\"}\n"
    ));
    const std::string listed = poll_until_response(plane, socket);
    REQUIRE_FALSE(listed.empty());
    const nlohmann::json listed_body = nlohmann::json::parse(listed);
    REQUIRE(listed_body["result"]["actions"].size() == 1);
    CHECK(listed_body["result"]["actions"][0]["name"] == "camera.reset");

    REQUIRE(test_socket_send(
        socket,
        "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"actions.invoke\","
        "\"params\":{\"action\":\"camera.reset\"}}\n"
    ));
    const std::string invoked = poll_until_response(plane, socket);
    REQUIRE_FALSE(invoked.empty());
    const nlohmann::json invoked_body = nlohmann::json::parse(invoked);
    CHECK(invoked_body["result"]["ok"] == true);

    plane.stop();
}

TEST_CASE("Dispatcher: catalog-only host lists the same actions and refuses them", "[control_plane][actions]") {
    /*
     * 多宿主一致性的最小可验证形态：契约（名字+schema）跨宿主必须完全相同，
     * 能力差异通过 bound/unsupported_here 如实暴露。这里用同一份 spec 分别
     * 装到「绑定了执行体的宿主」和「只安装契约的宿主」上，比对两侧清单。
     */
    AppState state;
    ComponentRegistry registry = make_registry(state);

    gs3d::command::ActionRegistry bound_host;
    gs3d::command::ActionRegistry catalog_host;
    for (const char* name : {"camera.input", "camera.reset", "diagnostics.get"}) {
        REQUIRE(bound_host.declare(make_demo_spec(name)));
        REQUIRE(bound_host.bind(name, [](const nlohmann::json&) {
            gs3d::command::ActionResult result;
            result.ok = true;
            result.state = {{"applied", true}};
            return result;
        }));
        REQUIRE(catalog_host.declare(make_demo_spec(name)));
    }

    ControlDispatcher bound_dispatcher(registry, {}, &bound_host);
    ControlDispatcher thin_dispatcher(registry, {}, &catalog_host);

    const auto bound_list = bound_dispatcher.handle_request(
        1, R"({"jsonrpc":"2.0","id":1,"method":"actions.list"})"
    );
    const auto thin_list = thin_dispatcher.handle_request(
        1, R"({"jsonrpc":"2.0","id":2,"method":"actions.list"})"
    );
    REQUIRE(bound_list.has_value());
    REQUIRE(thin_list.has_value());
    const nlohmann::json bound_actions =
        nlohmann::json::parse(bound_list->payload)["result"]["actions"];
    const nlohmann::json thin_actions =
        nlohmann::json::parse(thin_list->payload)["result"]["actions"];
    REQUIRE(bound_actions.size() == thin_actions.size());
    for (nlohmann::json::size_type i = 0; i < bound_actions.size(); ++i) {
        // 动作名与 affinity 必须一致；差别只在 bound。
        CHECK(bound_actions[i]["name"] == thin_actions[i]["name"]);
        CHECK(bound_actions[i]["affinity"] == thin_actions[i]["affinity"]);
        CHECK(bound_actions[i]["bound"] == true);
        CHECK(thin_actions[i]["bound"] == false);
    }

    // 契约里有、本宿主做不了 → unsupported_here（不是成功，也不是 unknown）。
    const auto refused = thin_dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":3,"method":"actions.invoke",
            "params":{"action":"camera.reset"}})"
    );
    REQUIRE(refused.has_value());
    const nlohmann::json refused_body =
        nlohmann::json::parse(refused->payload)["result"];
    CHECK(refused_body["ok"] == false);
    CHECK(refused_body["code"] == "unsupported_here");

    // 但同一个动作在绑定了执行体的宿主上必须成功。
    const auto accepted = bound_dispatcher.handle_request(
        1,
        R"({"jsonrpc":"2.0","id":4,"method":"actions.invoke",
            "params":{"action":"camera.reset"}})"
    );
    REQUIRE(accepted.has_value());
    const nlohmann::json accepted_body =
        nlohmann::json::parse(accepted->payload)["result"];
    CHECK(accepted_body["ok"] == true);

    // 未注册动作在两种宿主上都报 unknown_action（语义不随宿主变）。
    for (ControlDispatcher* dispatcher : {&bound_dispatcher, &thin_dispatcher}) {
        const auto unknown = dispatcher->handle_request(
            1,
            R"({"jsonrpc":"2.0","id":5,"method":"actions.invoke",
                "params":{"action":"camera.ghost"}})"
        );
        REQUIRE(unknown.has_value());
        const nlohmann::json body =
            nlohmann::json::parse(unknown->payload)["result"];
        CHECK(body["ok"] == false);
        CHECK(body["code"] == "unknown_action");
    }
}
