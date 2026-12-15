#include "command/ActionRegistry.hpp"

#include <catch2/catch_test_macros.hpp>

#include <cstddef>
#include <string>

using gs3d::command::ActionResult;
using gs3d::command::ActionRegistry;
using gs3d::command::ActionSpec;
using gs3d::command::ThreadAffinity;
using gs3d::command::to_json;

namespace {

ActionSpec make_spec(
    std::string name, ThreadAffinity affinity = ThreadAffinity::main
) {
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

TEST_CASE("envelope_schema describes the real to_json shape") {
    const nlohmann::json schema = gs3d::command::envelope_schema(
        gs3d::command::object_schema(
            nlohmann::json{{"point_size", {{"type", "number"}}}})
    );
    const auto& properties = schema["properties"];
    CHECK(properties["ok"]["type"] == "boolean");
    CHECK(properties["code"]["type"] == "string");
    CHECK(properties["error"]["type"] == "string");
    CHECK(properties["warnings"]["type"] == "array");
    CHECK(properties["warnings"]["items"]["type"] == "string");
    CHECK(properties["state"]["properties"]["point_size"]["type"] == "number");
    // 失败信封的 state 是 null，所以声明必须是 object|null 联合。
    CHECK(properties["state"]["type"].is_array());
    CHECK(properties["state"]["type"] ==
          nlohmann::json::array({"object", "null"}));
    // evidence 默认可为 null：大多数动作不产出证据。
    CHECK(properties["evidence"]["type"].is_array());
    CHECK(schema["required"] == nlohmann::json::array({"ok"}));

    // 成功信封必须落在 schema 声明内（两边同源，不是各写一份）。
    ActionResult success;
    success.ok = true;
    success.state = {{"point_size", 2.5}};
    const nlohmann::json envelope = to_json(success);
    CHECK_FALSE(gs3d::command::validate_envelope_state(schema, envelope["state"]).has_value());
}

TEST_CASE("validate_envelope_state catches drift between handler and schema") {
    const nlohmann::json schema = gs3d::command::envelope_schema(
        gs3d::command::object_schema(nlohmann::json{
            {"applied", {{"type", "boolean"}}},
            {"path", {{"type", "string"}}},
        })
    );

    // handler 改了字段名：schema 声明的 key 缺失。
    const auto missing = gs3d::command::validate_envelope_state(
        schema, nlohmann::json{{"applied", true}}
    );
    REQUIRE(missing.has_value());
    CHECK(missing->find("state.path") != std::string::npos);

    // 多返回了没声明的字段（漂移的另一半）。
    const auto extra = gs3d::command::validate_envelope_state(
        schema,
        nlohmann::json{{"applied", true}, {"path", "a"}, {"size", 1}}
    );
    REQUIRE(extra.has_value());
    CHECK(extra->find("state.size") != std::string::npos);

    // 类型写错。
    const auto wrong_type = gs3d::command::validate_envelope_state(
        schema, nlohmann::json{{"applied", "yes"}, {"path", "a"}}
    );
    REQUIRE(wrong_type.has_value());
    CHECK(wrong_type->find("state.applied") != std::string::npos);

    // integer 值满足 number 声明（JSON 里 3 也是合法 number）。
    const nlohmann::json number_schema = gs3d::command::envelope_schema(
        gs3d::command::object_schema(nlohmann::json{{"count", {{"type", "number"}}}})
    );
    CHECK_FALSE(gs3d::command::validate_envelope_state(
        number_schema, nlohmann::json{{"count", 7}}
    ).has_value());

    // 联合类型（拾取未命中时 point 为 null）。
    const nlohmann::json union_schema = gs3d::command::envelope_schema(
        gs3d::command::object_schema(nlohmann::json{
            {"point", {{"type", nlohmann::json::array({"array", "null"})}}}})
    );
    CHECK_FALSE(gs3d::command::validate_envelope_state(
        union_schema, nlohmann::json{{"point", nullptr}}
    ).has_value());
    CHECK_FALSE(gs3d::command::validate_envelope_state(
        union_schema, nlohmann::json{{"point", {1, 2, 3, 4}}}
    ).has_value());
    CHECK(gs3d::command::validate_envelope_state(
        union_schema, nlohmann::json{{"point", "nope"}}
    ).has_value());
}

TEST_CASE("Failure envelope with null state is not a schema violation", "[schema]") {
    const nlohmann::json schema = gs3d::command::envelope_schema(
        gs3d::command::object_schema(
            nlohmann::json{{"applied", {{"type", "boolean"}}}})
    );
    ActionResult failure;
    failure.ok = false;
    failure.code = "unknown_action";
    failure.error = "unknown action: camera.ghost";
    const nlohmann::json envelope = to_json(failure);
    REQUIRE(envelope["state"].is_null());
    // 若把 state 只声明成 object，每次动作失败都会被误报成契约违规。
    CHECK_FALSE(gs3d::command::validate_envelope_state(
        schema, envelope["state"]
    ).has_value());
}

TEST_CASE("validate_envelope_state is permissive when nothing was declared") {
    // 旧式/未声明 result_schema 的动作不该因为缺声明而被判为失败。
    CHECK_FALSE(gs3d::command::validate_envelope_state(
        nlohmann::json{{"type", "object"}}, nlohmann::json{{"anything", 1}}
    ).has_value());
    CHECK_FALSE(gs3d::command::validate_envelope_state(
        nlohmann::json::object(), nullptr
    ).has_value());
}

TEST_CASE("Declared-only actions keep the contract but refuse execution", "[catalog]") {
    /*
     * 多宿主一致性的机制：契约（名字+schema+affinity）跨宿主必须相同，
     * 执行体只能碰本宿主拥有的东西。所以声明与绑定分开，做不了的动作
     * 由 invoke 统一报 unsupported_here。
     */
    ActionRegistry catalog_only;
    REQUIRE(catalog_only.declare(make_spec("camera.reset")));
    CHECK(catalog_only.contains("camera.reset"));
    CHECK_FALSE(catalog_only.bound("camera.reset"));

    const ActionResult result =
        catalog_only.invoke("camera.reset", nlohmann::json::object());
    CHECK_FALSE(result.ok);
    CHECK(result.code == "unsupported_here");
    // 不能报成 unknown_action：动作名是对的，只是本宿主驱动不了它。
    CHECK(result.code != "unknown_action");

    // 契约仍然完整可见：list/describe 与绑定了执行体的宿主给出同样的名字。
    const nlohmann::json listed = catalog_only.list();
    REQUIRE(listed.size() == 1);
    CHECK(listed[0]["name"] == "camera.reset");
    CHECK(listed[0]["bound"] == false);
    CHECK(catalog_only.describe("camera.reset")["bound"] == false);
}

TEST_CASE("Binding requires a prior declaration and happens at most once", "[catalog]") {
    ActionRegistry registry;
    // 没声明过就绑：拒绝（否则会凭空造出一个没有 schema 的动作）。
    CHECK_FALSE(registry.bind("camera.reset", echo_handler));
    CHECK_FALSE(registry.contains("camera.reset"));

    REQUIRE(registry.declare(make_spec("camera.reset")));
    REQUIRE(registry.bind("camera.reset", echo_handler));
    CHECK(registry.bound("camera.reset"));

    // 重复绑定必须失败：偷换执行体会让已发布的行为悄悄改变。
    CHECK_FALSE(registry.bind("camera.reset", echo_handler));
    // declare 重名同样失败，契约不会被第二份声明覆盖。
    CHECK_FALSE(registry.declare(make_spec("camera.reset")));
    CHECK(registry.size() == 1);

    // 空 handler 既不是合法声明也不是合法绑定。
    ActionRegistry other;
    CHECK_FALSE(other.declare(make_spec("")));
    CHECK_FALSE(other.bind("camera.reset", nullptr));
}

TEST_CASE("A second host with the same catalog reports the same action set", "[catalog]") {
    ActionRegistry engine_host;
    ActionRegistry thin_host;
    const char* names[] = {"camera.input", "camera.reset", "diagnostics.get"};
    for (const char* name : names) {
        REQUIRE(engine_host.declare(make_spec(name)));
        REQUIRE(engine_host.bind(name, echo_handler));
        // 另一宿主只安装契约，不驱动渲染线程。
        REQUIRE(thin_host.declare(make_spec(name)));
    }

    const nlohmann::json engine_list = engine_host.list();
    const nlohmann::json thin_list = thin_host.list();
    REQUIRE(engine_list.size() == thin_list.size());
    for (std::size_t i = 0; i < engine_list.size(); ++i) {
        const nlohmann::json& engine_entry = engine_list[i];
        const nlohmann::json& thin_entry = thin_list[i];
        CHECK(engine_entry["name"] == thin_entry["name"]);
        CHECK(engine_entry["affinity"] == thin_entry["affinity"]);
        CHECK(engine_entry["bound"] == true);
        CHECK(thin_entry["bound"] == false);
        // describe 给出的 schema 必须逐字段相同：契约只有一份。
        CHECK(engine_host.describe(engine_entry["name"])["params_schema"] ==
              thin_host.describe(thin_entry["name"])["params_schema"]);
    }
}

TEST_CASE("Unknown parameter keys are refused instead of silently ignored",
          "[validation]") {
    /*
     * read_number 只认自己声明的字段名，未知键过去被整句忽略：调用方写错字段名时
     * 动作会以「全零输入」执行成功并回报 applied:true。实测传 {"yaw":0.6} 给
     * camera.input（真实字段 rotDx）就是这个结果——相机没动却说已生效。
     * 现在 params_schema.properties 就是白名单，由注册表统一卡住。
     */
    ActionRegistry registry;
    REQUIRE(registry.register_action(
        make_spec("camera.input", ThreadAffinity::render), echo_handler
    ));

    // ① 声明过的键照常通过。
    const ActionResult ok =
        registry.invoke("camera.input", nlohmann::json{{"value", 2.5}});
    CHECK(ok.ok);

    // ② 未知键必须 invalid_params，且把写错的键与声明的键都说出来。
    const ActionResult bad =
        registry.invoke("camera.input", nlohmann::json{{"yaw", 0.6}});
    CHECK_FALSE(bad.ok);
    CHECK(bad.code == "invalid_params");
    CHECK(bad.error.find("yaw") != std::string::npos);
    CHECK(bad.error.find("value") != std::string::npos);
    // 不能悄悄算成功：state 必须为空。
    CHECK(bad.state.is_null());

    // ③ 混合情形同样拒绝：部分正确不构成放行理由。
    const ActionResult mixed = registry.invoke(
        "camera.input", nlohmann::json{{"value", 1.0}, {"pitch", 0.2}}
    );
    CHECK_FALSE(mixed.ok);
    CHECK(mixed.code == "invalid_params");

    // ④ 无参数动作（没声明 properties）拒绝任何键，null/空对象照旧放行。
    // 用专用空实现，不用 echo_handler：它依赖 params["value"]，缺字段会自己报错，
    // 那样测不到注册表这一层。
    const auto noop = [](const nlohmann::json&) {
        ActionResult r;
        r.ok = true;
        r.code = "ok";
        r.state = nlohmann::json{{"applied", true}};
        return r;
    };
    ActionSpec no_params;
    no_params.name = "cache.clear";
    no_params.summary = "测试动作";
    no_params.params_schema = nlohmann::json{{"type", "object"}};
    REQUIRE(registry.register_action(no_params, noop));
    CHECK(registry.invoke("cache.clear", nullptr).ok);
    CHECK(registry.invoke("cache.clear", nlohmann::json::object()).ok);
    const ActionResult extra =
        registry.invoke("cache.clear", nlohmann::json{{"force", true}});
    CHECK_FALSE(extra.ok);
    CHECK(extra.code == "invalid_params");
    CHECK(extra.error.find("force") != std::string::npos);

    // ⑤ 不存在的动作仍报 unknown_action，不被新校验抢走错误码。
    CHECK(registry.invoke("camera.nope", nlohmann::json{{"yaw", 1}}).code ==
          "unknown_action");
}
