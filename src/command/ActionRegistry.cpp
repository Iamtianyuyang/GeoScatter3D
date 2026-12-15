#include "command/ActionRegistry.hpp"

#include <algorithm>
#include <utility>

namespace gs3d::command {

std::string_view to_string(ThreadAffinity affinity) noexcept {
    switch (affinity) {
        case ThreadAffinity::main:
            return "main";
        case ThreadAffinity::render:
            return "render";
        case ThreadAffinity::any:
            return "any";
    }
    return "any";
}

bool ActionRegistry::register_action(ActionSpec spec, ActionHandler handler) {
    // 原子注册必须带执行体；只想声明契约用 declare()。
    if (spec.name.empty() || !handler) {
        return false;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    // 先把 key 取出来：emplace 的实参求值顺序未定义，直接把 spec.name 与
    // std::move(spec) 写在同一个调用里会读到被移走的空字符串。
    const std::string name = spec.name;
    const auto inserted = entries_.emplace(
        name, Entry{std::move(spec), std::move(handler)}
    );
    return inserted.second;
}

bool ActionRegistry::declare(ActionSpec spec) {
    if (spec.name.empty()) {
        return false;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    const std::string name = spec.name;
    return entries_
        .emplace(name, Entry{std::move(spec), ActionHandler{}})
        .second;
}

bool ActionRegistry::bind(std::string_view name, ActionHandler handler) {
    if (!handler) {
        return false;
    }
    std::lock_guard<std::mutex> lock(mutex_);
    const auto it = entries_.find(name);
    if (it == entries_.end() || it->second.handler) {
        return false;  // 未登记，或已经绑过（不允许偷换执行体）
    }
    it->second.handler = std::move(handler);
    return true;
}

bool ActionRegistry::bound(std::string_view name) const {
    std::lock_guard<std::mutex> lock(mutex_);
    const auto it = entries_.find(name);
    return it != entries_.end() && static_cast<bool>(it->second.handler);
}

bool ActionRegistry::contains(std::string_view name) const {
    std::lock_guard<std::mutex> lock(mutex_);
    return entries_.find(name) != entries_.end();
}

std::size_t ActionRegistry::size() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return entries_.size();
}

nlohmann::json ActionRegistry::list() const {
    std::lock_guard<std::mutex> lock(mutex_);
    nlohmann::json actions = nlohmann::json::array();
    for (const auto& [name, entry] : entries_) {
        actions.push_back({
            {"name", name},
            {"summary", entry.spec.summary},
            {"affinity", to_string(entry.spec.affinity)},
            // 契约在本宿主是否真的可执行。跨宿主动作集必须一致，
            // 但能力可以不同，所以把它如实报出来而不是藏起来。
            {"bound", static_cast<bool>(entry.handler)},
        });
    }
    return actions;
}

nlohmann::json ActionRegistry::describe(std::string_view name) const {
    std::lock_guard<std::mutex> lock(mutex_);
    const auto it = entries_.find(name);
    if (it == entries_.end()) {
        return nullptr;
    }
    const ActionSpec& spec = it->second.spec;
    return nlohmann::json{
        {"name", spec.name},
        {"summary", spec.summary},
        {"affinity", to_string(spec.affinity)},
        {"params_schema", spec.params_schema},
        {"result_schema", spec.result_schema},
        {"bound", static_cast<bool>(it->second.handler)},
    };
}

namespace {

/*
 * 参数键白名单校验（声明即契约）。
 *
 * 为什么集中在注册表、而不是每个 handler 各自写：read_number 只认自己那几个
 * 字段名，未知键会被整句忽略。实测踩过：给 camera.input 传 {"yaw":0.6}（真实
 * 字段是 rotDx）时五个输入全部归零，camera_input(0,0,0,0,0) 返回成功，动作回报
 * applied:true —— 相机一点没动却告知调用方「已生效」。把「写错字段名」伪装成
 * 「执行成功」比报错恶劣得多，调用方永远不会怀疑自己。
 *
 * 旧行为里只有 camera.input 声明了 additionalProperties:false，但声明了却没人执行；
 * 声明与校验不一致等于没有声明。现在凡有 params_schema 的动作统一按白名单卡，
 * 无参数动作拒绝任何键。必填键缺失不能用默认数字代替。
 */
bool validate_params(
    const nlohmann::json& schema,
    const nlohmann::json& params,
    ActionResult& result
) {
    if (!params.is_object() && !params.is_null()) {
        result.code = "invalid_params";
        result.error = "parameters must be an object";
        return false;
    }
    if (schema.contains("required") && schema["required"].is_array()) {
        for (const auto& key : schema["required"]) {
            if (!key.is_string()) continue;
            const auto& name = key.get_ref<const std::string&>();
            if (!params.contains(name)) {
                result.code = "invalid_params";
                result.error = "missing required parameter " + name;
                return false;
            }
        }
    }
    if (params.empty()) return true;
    static const nlohmann::json no_props = nlohmann::json::object();
    const bool has_props = schema.is_object() &&
                           schema.contains("properties") &&
                           schema["properties"].is_object();
    const nlohmann::json& props = has_props ? schema["properties"] : no_props;

    std::string unknown;
    for (const auto& item : params.items()) {
        if (props.contains(item.key())) continue;
        if (!unknown.empty()) unknown += ", ";
        unknown += item.key();
    }
    if (unknown.empty()) return true;

    std::string declared;
    for (auto it = props.begin(); it != props.end(); ++it) {
        if (!declared.empty()) declared += ", ";
        declared += it.key();
    }
    result.code = "invalid_params";
    result.error = "unknown parameter(s): " + unknown + "; declared: " +
                   (declared.empty() ? std::string("<none>") : declared);
    return false;
}

}  // namespace

ActionResult ActionRegistry::invoke(
    std::string_view name, const nlohmann::json& params
) {
    ActionHandler handler;
    nlohmann::json params_schema;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto it = entries_.find(name);
        if (it == entries_.end()) {
            ActionResult result;
            result.code = "unknown_action";
            result.error = "unknown action: " + std::string(name);
            return result;
        }
        if (!it->second.handler) {
            /*
             * 契约里有、本宿主做不了：明确拒绝。静默成功会让 agent 以为状态
             * 已经改了，而把它当 unknown_action 又会让客户端以为动作名写错。
             */
            ActionResult result;
            result.code = "unsupported_here";
            result.error =
                "action not supported by this host: " + std::string(name);
            return result;
        }
        handler = it->second.handler;
        params_schema = it->second.spec.params_schema;
    }
    // 声明的字段名就是白名单：未知参数先拒绝，再交给 handler。
    {
        ActionResult check;
        if (!validate_params(params_schema, params, check)) {
            check.ok = false;
            return check;
        }
    }
    // 句柄在锁外调用：动作内部可能再访问注册表，避免自锁。
    return handler(params);
}

nlohmann::json to_json(const ActionResult& result) {
    nlohmann::json out{
        {"ok", result.ok},
        {"state", result.state},
        {"warnings", result.warnings},
        {"evidence", result.evidence},
    };
    if (!result.ok) {
        out["code"] = result.code.empty() ? "rejected" : result.code;
        out["error"] = result.error.empty() ? "action failed" : result.error;
    }
    return out;
}

nlohmann::json object_schema(nlohmann::json properties) {
    if (!properties.is_object()) properties = nlohmann::json::object();
    return nlohmann::json{
        {"type", "object"},
        {"properties", std::move(properties)},
    };
}

nlohmann::json envelope_schema(
    nlohmann::json state_schema, nlohmann::json evidence_schema
) {
    if (!state_schema.is_object()) {
        state_schema = nlohmann::json{{"type", "object"}};
    } else {
        /*
         * state 声明成 object|null：失败信封里 state 就是 null（to_json 总是
         * 带上这个键）。不写成联合的话，每一次动作失败都会被 structuredContent
         * 校验误判成"契约违规"，把真正的错误原因淹掉。
         */
        state_schema["type"] = nlohmann::json::array({"object", "null"});
    }
    if (!evidence_schema.is_object()) {
        evidence_schema = nlohmann::json{
            {"type", nlohmann::json::array({"object", "null"})}};
    }
    return nlohmann::json{
        {"type", "object"},
        {"properties",
         {{"ok", {{"type", "boolean"}}},
          {"code", {{"type", "string"}}},
          {"state", std::move(state_schema)},
          {"warnings",
           {{"type", "array"}, {"items", {{"type", "string"}}}}},
          {"evidence", std::move(evidence_schema)},
          {"error", {{"type", "string"}}}}},
        {"required", nlohmann::json::array({"ok"})},
    };
}

namespace {

/// JSON 值的类型名，与 schema 里的 "type" 对齐。
std::string_view json_type_name(const nlohmann::json& value) {
    if (value.is_null()) return "null";
    if (value.is_boolean()) return "boolean";
    if (value.is_number_integer()) return "integer";
    if (value.is_number()) return "number";
    if (value.is_string()) return "string";
    if (value.is_array()) return "array";
    return "object";
}

/// schema 声明类型是否接受该值（integer ⊂ number）。
bool type_accepts(const std::string& declared, const nlohmann::json& value) {
    const std::string_view actual = json_type_name(value);
    if (declared == actual) return true;
    if (declared == "number" && actual == "integer") return true;
    return false;
}

} // namespace

std::optional<std::string> validate_envelope_state(
    const nlohmann::json& result_schema, const nlohmann::json& state
) {
    if (!result_schema.is_object() ||
        !result_schema.contains("properties")) {
        return std::nullopt;  // 没有可校验的声明，不报错
    }
    const auto& envelope = result_schema["properties"];
    if (!envelope.contains("state") ||
        !envelope["state"].contains("properties")) {
        return std::nullopt;
    }
    // state 为 null 且声明允许 null（失败信封）：没有字段可校。
    if (state.is_null()) {
        const auto& type = envelope["state"]["type"];
        const bool nullable = type.is_array() &&
            std::find(type.begin(), type.end(), "null") != type.end();
        if (nullable) return std::nullopt;
    }
    const auto& declared = envelope["state"]["properties"];

    for (const auto& [key, schema] : declared.items()) {
        if (!state.is_object() || !state.contains(key)) {
            return "state." + key + " declared in schema but missing in result";
        }
        if (!schema.is_object() || !schema.contains("type")) continue;
        const auto& type = schema["type"];
        if (type.is_string()) {
            if (!type_accepts(type.get<std::string>(), state[key])) {
                return "state." + key + " expected " +
                    type.get<std::string>() + ", got " +
                    std::string(json_type_name(state[key]));
            }
        } else if (type.is_array()) {
            bool matched = false;
            for (const auto& option : type) {
                if (option.is_string() &&
                    type_accepts(option.get<std::string>(), state[key])) {
                    matched = true;
                    break;
                }
            }
            if (!matched) {
                return "state." + key + " type not in declared union";
            }
        }
    }
    if (state.is_object()) {
        for (const auto& [key, value] : state.items()) {
            if (!declared.contains(key)) {
                return "state." + key + " returned but not declared in schema";
            }
        }
    }
    return std::nullopt;
}

} // namespace gs3d::command
