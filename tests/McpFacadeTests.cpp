#include "command/ActionRegistry.hpp"
#include "mcp/McpFacade.hpp"

#include <catch2/catch_test_macros.hpp>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#else
#include <unistd.h>
#endif

#include <algorithm>
#include <string>
#include <vector>

using gs3d::mcp::Backend;
using gs3d::mcp::BackendError;
using gs3d::mcp::build_tools;
using gs3d::mcp::handle_line;
using gs3d::mcp::ServerInfo;
using gs3d::mcp::Session;

namespace {

/// 假的引擎控制面：只实现 actions.list / actions.describe / actions.invoke。
class FakeControlPlaneBackend final : public Backend {
public:
    std::vector<std::string> calls;

    nlohmann::json call(
        const std::string& method, const nlohmann::json& params
    ) override {
        calls.push_back(method);
        if (method == "actions.list") {
            return {
                {"ok", true},
                {"actions",
                 nlohmann::json::array({
                     {{"name", "camera.input"},
                      {"summary", "增量相机输入"},
                      {"affinity", "render"}},
                     {{"name", "camera.reset"},
                      {"summary", "相机复位"},
                      {"affinity", "render"}},
                 })},
            };
        }
        if (method == "actions.describe") {
            const std::string name = params.value("action", std::string{});
            if (name != "camera.input" && name != "camera.reset") {
                throw BackendError{-32602, "unknown action: " + name};
            }
            return {
                {"ok", true},
                {"action",
                 {{"name", name},
                  {"summary", "测试动作"},
                  {"params_schema",
                   {{"type", "object"},
                    {"properties", {{"scrollY", {{"type", "number"}}}}}}},
                  {"result_schema",
                   gs3d::command::envelope_schema(
                       gs3d::command::object_schema(nlohmann::json{
                           {"applied", {{"type", "boolean"}}}}))}}},
            };
        }
        if (method == "actions.invoke") {
            const std::string name = params.value("action", std::string{});
            if (name == "camera.reset") {
                return {{"ok", true}, {"state", {{"applied", true}}}};
            }
            return {{"ok", false},
                    {"code", "unknown_action"},
                    {"error", "unknown action: " + name}};
        }
        throw BackendError{-32601, "method not found: " + method};
    }
};

} // namespace

TEST_CASE("MCP tools/list mirrors the action registry names and schemas") {
    FakeControlPlaneBackend backend;
    const nlohmann::json tools = build_tools(backend);

    REQUIRE(tools.is_array());
    REQUIRE(tools.size() == 2);
    // 顺序与 actions.list 一致，便于客户端做 diff 断言。
    CHECK(tools[0]["name"] == "camera.input");
    CHECK(tools[1]["name"] == "camera.reset");
    CHECK(tools[0]["description"] == "增量相机输入");
    // inputSchema 必须原样来自 params_schema（不做二次翻译）。
    CHECK(tools[0]["inputSchema"]["properties"]["scrollY"]["type"] == "number");
    CHECK(tools[0]["inputSchema"]["type"] == "object");
}

TEST_CASE("MCP initialize reports tools capability and protocol version") {
    FakeControlPlaneBackend backend;
    Session session;
    const auto response = session.handle_line(
        R"({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}})", backend
    );
    REQUIRE(response.has_value());
    const nlohmann::json& body = *response;
    CHECK(body["id"] == 1);
    // 客户端没给版本 → 回退到服务器默认（最新已实现）版本。
    CHECK(body["result"]["protocolVersion"] == "2025-06-18");
    CHECK_FALSE(session.negotiated_from_client());
    REQUIRE(body["result"]["capabilities"].contains("tools"));
    CHECK(body["result"]["serverInfo"]["name"] == "gs3d");
}

TEST_CASE("MCP echoes a supported protocol version and remembers it") {
    FakeControlPlaneBackend backend;
    Session session;
    const auto response = session.handle_line(
        R"({"jsonrpc":"2.0","id":1,"method":"initialize",
            "params":{"protocolVersion":"2024-11-05"}})",
        backend
    );
    REQUIRE(response.has_value());
    CHECK((*response)["result"]["protocolVersion"] == "2024-11-05");
    CHECK(session.negotiated_from_client());
    // 协商结果必须持续到本会话结束：它决定后续 tools 能带哪些字段。
    CHECK(session.protocol_version() == "2024-11-05");
    CHECK_FALSE(session.structured_tool_output());

    Session modern;
    (void)modern.handle_line(
        R"({"jsonrpc":"2.0","id":1,"method":"initialize",
            "params":{"protocolVersion":"2025-06-18"}})",
        backend
    );
    CHECK(modern.structured_tool_output());
}

TEST_CASE("MCP falls back when the client asks for an unknown version") {
    FakeControlPlaneBackend backend;
    Session session;
    const auto response = session.handle_line(
        R"({"jsonrpc":"2.0","id":1,"method":"initialize",
            "params":{"protocolVersion":"1999-01-01"}})",
        backend
    );
    REQUIRE(response.has_value());
    // 不能回显一个我们没实现的版本，否则客户端会按不存在的语义发请求。
    CHECK((*response)["result"]["protocolVersion"] == "2025-06-18");
    CHECK_FALSE(session.negotiated_from_client());
}

TEST_CASE("Structured output availability follows the negotiated version") {
    CHECK(gs3d::mcp::supports_structured_tool_output("2025-06-18"));
    CHECK_FALSE(gs3d::mcp::supports_structured_tool_output("2025-03-26"));
    CHECK_FALSE(gs3d::mcp::supports_structured_tool_output("2024-11-05"));
    const auto& supported = gs3d::mcp::supported_protocol_versions();
    REQUIRE_FALSE(supported.empty());
    CHECK(std::is_sorted(supported.rbegin(), supported.rend()));
}

TEST_CASE("MCP notifications produce no response") {
    FakeControlPlaneBackend backend;
    const auto response = handle_line(
        R"({"jsonrpc":"2.0","method":"notifications/initialized"})",
        backend, ServerInfo{}
    );
    CHECK_FALSE(response.has_value());
}

TEST_CASE("MCP tools/call maps ok and failure without rewriting semantics") {
    FakeControlPlaneBackend backend;

    const auto ok = handle_line(
        R"({"jsonrpc":"2.0","id":2,"method":"tools/call",
            "params":{"name":"camera.reset","arguments":{}}})",
        backend, ServerInfo{}
    );
    REQUIRE(ok.has_value());
    CHECK((*ok)["result"]["isError"] == false);
    REQUIRE((*ok)["result"]["content"].size() == 1);
    CHECK((*ok)["result"]["content"][0]["type"] == "text");
    // 原生信封被原样带回（含 ok/state），MCP 不重写成功语义。
    const nlohmann::json payload =
        nlohmann::json::parse((*ok)["result"]["content"][0]["text"].get<std::string>());
    CHECK(payload["ok"] == true);
    CHECK(payload["state"]["applied"] == true);

    const auto failed = handle_line(
        R"({"jsonrpc":"2.0","id":3,"method":"tools/call",
            "params":{"name":"camera.ghost","arguments":{}}})",
        backend, ServerInfo{}
    );
    REQUIRE(failed.has_value());
    CHECK((*failed)["result"]["isError"] == true);
    const nlohmann::json failed_payload = nlohmann::json::parse(
        (*failed)["result"]["content"][0]["text"].get<std::string>());
    CHECK(failed_payload["ok"] == false);
    CHECK(failed_payload["code"] == "unknown_action");
}

TEST_CASE("MCP tools/call forwards arguments verbatim as action params") {
    /*
     * 注意 RecordingBackend 会被调用两次：actions.invoke（带 arguments）与
     * actions.describe（取 result_schema 以校验 structuredContent）。facade 在
     * 支持结构化输出的协议版本上多一次本地往返，这是把契约做实而非省事。
     */
    struct RecordingBackend final : Backend {
        std::vector<std::string> methods;
        nlohmann::json last_params = nullptr;
        nlohmann::json call(
            const std::string& method, const nlohmann::json& params
        ) override {
            methods.push_back(method);
            if (method == "actions.invoke") last_params = params;
            return {{"ok", true}};
        }
    } backend;

    const auto response = handle_line(
        R"({"jsonrpc":"2.0","id":4,"method":"tools/call",
            "params":{"name":"camera.input","arguments":{"scrollY":2.5}}})",
        backend, ServerInfo{}
    );
    REQUIRE(response.has_value());
    CHECK(backend.last_params["action"] == "camera.input");
    CHECK(backend.last_params["params"]["scrollY"] == 2.5);
    CHECK(backend.methods ==
          std::vector<std::string>{"actions.invoke", "actions.describe"});
}

TEST_CASE("MCP rejects malformed input with JSON-RPC error codes") {
    FakeControlPlaneBackend backend;

    const auto broken = handle_line("{not json", backend, ServerInfo{});
    REQUIRE(broken.has_value());
    CHECK((*broken)["error"]["code"] == -32700);

    const auto unknown = handle_line(
        R"({"jsonrpc":"2.0","id":5,"method":"tools/unknown"})",
        backend, ServerInfo{}
    );
    REQUIRE(unknown.has_value());
    CHECK((*unknown)["error"]["code"] == -32601);

    const auto missing_name = handle_line(
        R"({"jsonrpc":"2.0","id":6,"method":"tools/call","params":{}})",
        backend, ServerInfo{}
    );
    REQUIRE(missing_name.has_value());
    CHECK((*missing_name)["error"]["code"] == -32602);
}

TEST_CASE("MCP tools/list tolerates an action without a description endpoint") {
    struct MissingDescribeBackend final : Backend {
        nlohmann::json call(
            const std::string& method, const nlohmann::json&
        ) override {
            if (method == "actions.list") {
                return {{"ok", true},
                        {"actions",
                         nlohmann::json::array(
                             {{{"name", "dataset.export"}, {"summary", ""}}})}};
            }
            throw BackendError{-32602, "unknown action"};
        }
    } backend;

    const nlohmann::json tools = build_tools(backend);
    REQUIRE(tools.size() == 1);
    CHECK(tools[0]["name"] == "dataset.export");
    // describe 失败不应让动作从 tools/list 消失，只是缺少 schema 细节。
    CHECK(tools[0]["inputSchema"]["type"] == "object");
}

TEST_CASE("parse_endpoint accepts what the engine writes") {
    const nlohmann::json value = {
        {"pid", 4242}, {"port", 51234}, {"transport", "tcp-jsonrpc"}};
    std::string error;
    const auto endpoint = gs3d::mcp::parse_endpoint(value, error);
    REQUIRE(endpoint.has_value());
    CHECK(endpoint->port == 51234);
    CHECK(endpoint->pid == 4242);
    CHECK(endpoint->transport == "tcp-jsonrpc");
    CHECK(error.empty());
}

TEST_CASE("parse_endpoint rejects unusable endpoints with a reason") {
    std::string error;

    CHECK_FALSE(gs3d::mcp::parse_endpoint(nlohmann::json(7), error).has_value());
    CHECK_FALSE(error.empty());

    error.clear();
    CHECK_FALSE(gs3d::mcp::parse_endpoint(
        nlohmann::json{{"transport", "tcp-jsonrpc"}}, error
    ).has_value());
    CHECK(error.find("port") != std::string::npos);

    // 字符串 port 不能让 std::atoi 悄悄变成 0 再拿去连接。
    error.clear();
    CHECK_FALSE(gs3d::mcp::parse_endpoint(
        nlohmann::json{{"port", "51234"}}, error
    ).has_value());

    // 越界端口必须拒绝，否则报错时看不出是端点坏了。
    error.clear();
    CHECK_FALSE(gs3d::mcp::parse_endpoint(
        nlohmann::json{{"port", 99999}}, error
    ).has_value());
    CHECK(error.find("99999") != std::string::npos);

    error.clear();
    CHECK_FALSE(gs3d::mcp::parse_endpoint(
        nlohmann::json{{"port", 0}}, error
    ).has_value());
}
/*
 * 端点残留判定：引擎只在 controlStop()/销毁路径上删端点文件，被强杀或 Flutter
 * 关窗直接退进程时文件会留在原地。以前只会报“端口无人监听”，现在要把
 * “该删文件重启 App”和“负本没开控制面”区分开。
 */
TEST_CASE("endpoint_stale_reason flags endpoints written by an exited host") {
    // 注入谓词：不依赖真实进程表，也不依赖 pid 是否被复用。
    const auto dead = [](long long) { return false; };
    const auto living = [](long long) { return true; };

    const gs3d::mcp::ControlEndpoint host_gone{.port = 51234, .pid = 4242};
    const auto stale = gs3d::mcp::endpoint_stale_reason(host_gone, dead);
    REQUIRE(stale.has_value());
    // 原因里必须带 pid：运维要拿它对号，不然只是换个说法的“不可达”。
    CHECK(stale->find("4242") != std::string::npos);

    CHECK_FALSE(gs3d::mcp::endpoint_stale_reason(host_gone, living).has_value());

    // 旧版本端点文件没有 pid 字段：信息不足就不下结论，不能误判为残留。
    const gs3d::mcp::ControlEndpoint no_pid{.port = 51234, .pid = 0};
    CHECK_FALSE(gs3d::mcp::endpoint_stale_reason(no_pid, dead).has_value());
}

TEST_CASE("process_alive reports the current process and an impossible pid") {
#ifdef _WIN32
    const auto self = static_cast<long long>(::GetCurrentProcessId());
    // 超出 DWORD 有效 pid 空问的大数，必定不存在。
    const long long impossible = 4000000000LL;
#else
    const auto self = static_cast<long long>(::getpid());
    const long long impossible = 4000000000LL;
#endif
    CHECK(gs3d::mcp::process_alive(self));
    CHECK_FALSE(gs3d::mcp::process_alive(impossible));

    // pid<=0 是“没有信息”，一律当活：误删可用端点比漏报贵。
    CHECK(gs3d::mcp::process_alive(0));
    CHECK(gs3d::mcp::process_alive(-1));

    // 真实现同样要把自己这份端点判为可用。
    const gs3d::mcp::ControlEndpoint mine{.port = 51234, .pid = self};
    CHECK_FALSE(gs3d::mcp::endpoint_stale_reason(mine).has_value());
}

TEST_CASE("tools/list carries outputSchema identical to actions.describe") {    FakeControlPlaneBackend backend;
    Session session;  // 默认协商到最新已实现版本
    const auto response = session.handle_line(
        R"({"jsonrpc":"2.0","id":1,"method":"tools/list"})", backend
    );
    REQUIRE(response.has_value());
    const nlohmann::json tools = (*response)["result"]["tools"];
    REQUIRE(tools.size() == 2);

    for (const auto& tool : tools) {
        REQUIRE(tool.contains("outputSchema"));
        CHECK(tool["outputSchema"].contains("properties"));
        CHECK(tool["outputSchema"]["properties"].contains("state"));
        CHECK(tool["outputSchema"]["properties"]["ok"]["type"] == "boolean");

        // 一致性不是靠约定：与注册表声明逐字段比对。
        const nlohmann::json declared = backend.call(
            "actions.describe", nlohmann::json{{"action", tool["name"]}}
        );
        CHECK(tool["outputSchema"] == declared["action"]["result_schema"]);
        CHECK(tool["inputSchema"] == declared["action"]["params_schema"]);
    }
}

TEST_CASE("Legacy protocol version omits outputSchema and structuredContent") {
    FakeControlPlaneBackend backend;
    Session legacy;
    (void)legacy.handle_line(
        R"({"jsonrpc":"2.0","id":1,"method":"initialize",
            "params":{"protocolVersion":"2024-11-05"}})",
        backend
    );

    const auto listed = legacy.handle_line(
        R"({"jsonrpc":"2.0","id":2,"method":"tools/list"})", backend
    );
    REQUIRE(listed.has_value());
    CHECK_FALSE((*listed)["result"]["tools"][0].contains("outputSchema"));

    const auto called = legacy.handle_line(
        R"({"jsonrpc":"2.0","id":3,"method":"tools/call",
            "params":{"name":"camera.reset","arguments":{}}})",
        backend
    );
    REQUIRE(called.has_value());
    // 旧客户端不该收到它没在规范里见过的字段。
    CHECK_FALSE((*called)["result"].contains("structuredContent"));
    CHECK((*called)["result"].contains("content"));
}

TEST_CASE("tools/call returns structuredContent validated against the schema") {
    FakeControlPlaneBackend backend;
    Session session;
    const auto called = session.handle_line(
        R"({"jsonrpc":"2.0","id":4,"method":"tools/call",
            "params":{"name":"camera.reset","arguments":{}}})",
        backend
    );
    REQUIRE(called.has_value());
    REQUIRE((*called)["result"].contains("structuredContent"));
    const nlohmann::json structured = (*called)["result"]["structuredContent"];
    CHECK(structured["ok"] == true);
    CHECK(structured["state"]["applied"] == true);
    // content 仍然保留，便于只看文本的老客户端。
    CHECK((*called)["result"]["content"].size() >= 1);
}

TEST_CASE("Schema drift becomes a structured error instead of bad output") {
    // describe 声明 state.applied，invoke 却多返回了一个没声明的字段。
    struct DriftBackend final : Backend {
        nlohmann::json call(
            const std::string& method, const nlohmann::json&
        ) override {
            if (method == "actions.describe") {
                return {
                    {"ok", true},
                    {"action",
                     {{"name", "camera.reset"},
                      {"result_schema",
                       gs3d::command::envelope_schema(
                           gs3d::command::object_schema(nlohmann::json{
                               {"applied", {{"type", "boolean"}}}}))}}},
                };
            }
            return {{"ok", true},
                    {"state", {{"applied", true}, {"size", 3}}}};
        }
    } backend;
    Session session;

    const auto called = session.handle_line(
        R"({"jsonrpc":"2.0","id":5,"method":"tools/call",
            "params":{"name":"camera.reset","arguments":{}}})",
        backend
    );
    REQUIRE(called.has_value());
    CHECK((*called)["result"]["isError"] == true);
    CHECK_FALSE((*called)["result"].contains("structuredContent"));
    bool reported = false;
    for (const auto& block : (*called)["result"]["content"]) {
        if (block["text"].get<std::string>().find("result_schema violation") !=
            std::string::npos) {
            reported = true;
        }
    }
    CHECK(reported);
}
