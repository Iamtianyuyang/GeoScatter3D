#include "command/ActionRegistry.hpp"

#include <catch2/catch_test_macros.hpp>

#include <string>

using gs3d::command::ActionResult;
using gs3d::command::ActionRegistry;
using gs3d::command::ActionSpec;
using gs3d::command::ThreadAffinity;
using gs3d::command::to_json;

namespace {

ActionSpec make_spec(std::string name, ThreadAffinity affinity = ThreadAffinity::main) {
    ActionSpec spec;
    spec.name = std::move(name);
    spec.summary = "测试动作";
    spec.affinity = affinity;
    spec.params_schema = nlohmann::json{
        {"type", "object"},
        {"properties", {{"value", {{"type", "number"}}}}},
    };
    spec.result_schema = nlohmann::json{{"type", "object"}};
    return spec;
}

ActionResult echo_handler(const nlohmann::json& params) {
    ActionResult result;
    result.ok = params.contains("value") && params["value"].is_number();
    if (!result.ok) {
        result.error = "value required";
        return result;
    }
    result.state = {{"value", params["value"]}};
    return result;
}

} // namespace

TEST_CASE("ActionRegistry registers and lists actions by name") {
    ActionRegistry registry;
    REQUIRE(registry.register_action(make_spec("camera.reset"), echo_handler));
    REQUIRE(registry.register_action(
        make_spec("camera.input", ThreadAffinity::render), echo_handler
    ));

    CHECK(registry.size() == 2);
    CHECK(registry.contains("camera.reset"));
    CHECK_FALSE(registry.contains("camera.unknown"));

    const nlohmann::json listed = registry.list();
    REQUIRE(listed.is_array());
    REQUIRE(listed.size() == 2);
    // std::map 有序，list() 必须稳定排序，便于 MCP tools/list 断言。
    CHECK(listed[0]["name"] == "camera.input");
    CHECK(listed[1]["name"] == "camera.reset");
    CHECK(listed[0]["affinity"] == "render");
    CHECK(listed[0]["summary"] == "测试动作");
}

TEST_CASE("ActionRegistry rejects duplicate and malformed registrations") {
    ActionRegistry registry;
    REQUIRE(registry.register_action(make_spec("camera.reset"), echo_handler));
    // 同名不得覆盖已注册语义。
    CHECK_FALSE(registry.register_action(make_spec("camera.reset"), echo_handler));
    CHECK(registry.size() == 1);

    // 空名 / 空句柄都不是合法动作。
    CHECK_FALSE(registry.register_action(make_spec(""), echo_handler));
    CHECK_FALSE(registry.register_action(make_spec("camera.ghost"), nullptr));
    CHECK(registry.size() == 1);
}

TEST_CASE("ActionRegistry describe exposes both schemas") {
    ActionRegistry registry;
    REQUIRE(registry.register_action(make_spec("camera.input"), echo_handler));

    const nlohmann::json described = registry.describe("camera.input");
    REQUIRE(described.is_object());
    CHECK(described["name"] == "camera.input");
    CHECK(described["affinity"] == "main");
    REQUIRE(described["params_schema"].is_object());
    CHECK(described["params_schema"]["properties"].contains("value"));
    CHECK(described["result_schema"].is_object());

    CHECK(registry.describe("camera.missing").is_null());
}

TEST_CASE("ActionRegistry invoke is the only execution path") {
    ActionRegistry registry;
    REQUIRE(registry.register_action(make_spec("camera.input"), echo_handler));

    const ActionResult ok = registry.invoke("camera.input", {{"value", 2}});
    CHECK(ok.ok);
    CHECK(ok.state["value"] == 2);

    const ActionResult rejected = registry.invoke("camera.input", nlohmann::json::object());
    CHECK_FALSE(rejected.ok);
    CHECK(rejected.error == "value required");
    // 未显式分类的失败默认归类为 rejected（传输层不再靠文本匹配）。
    CHECK(rejected.code.empty());
    CHECK(to_json(rejected)["code"] == "rejected");

    const ActionResult unknown = registry.invoke("camera.missing", nlohmann::json::object());
    CHECK_FALSE(unknown.ok);
    CHECK(unknown.error == "unknown action: camera.missing");
    CHECK(unknown.code == "unknown_action");
    CHECK(to_json(unknown)["code"] == "unknown_action");
}

TEST_CASE("ActionRegistry invoke does not self-deadlock when handler re-enters") {
    ActionRegistry registry;
    REQUIRE(registry.register_action(
        make_spec("diagnostics.count"),
        [&registry](const nlohmann::json&) {
            ActionResult result;
            result.ok = true;
            result.state = {{"size", registry.size()}};
            return result;
        }
    ));
    const ActionResult result = registry.invoke("diagnostics.count", nullptr);
    REQUIRE(result.ok);
    CHECK(result.state["size"] == 1);
}

TEST_CASE("ActionResult serialization keeps ok semantics explicit") {
    ActionResult success;
    success.ok = true;
    success.state = {{"applied", true}};
    const nlohmann::json ok_json = to_json(success);
    CHECK(ok_json["ok"] == true);
    CHECK_FALSE(ok_json.contains("error"));

    ActionResult failure;
    failure.ok = false;
    failure.error = "camera.input rejected (code -2)";
    const nlohmann::json fail_json = to_json(failure);
    CHECK(fail_json["ok"] == false);
    CHECK(fail_json["error"] == "camera.input rejected (code -2)");

    ActionResult no_reason;
    no_reason.ok = false;
    CHECK(to_json(no_reason)["error"] == "action failed");
}

TEST_CASE("ThreadAffinity names are stable for transports") {
    CHECK(gs3d::command::to_string(ThreadAffinity::main) == "main");
    CHECK(gs3d::command::to_string(ThreadAffinity::render) == "render");
    CHECK(gs3d::command::to_string(ThreadAffinity::any) == "any");
}
