#include "command/ActionRegistry.hpp"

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
    };
}

ActionResult ActionRegistry::invoke(
    std::string_view name, const nlohmann::json& params
) {
    ActionHandler handler;
    {
        std::lock_guard<std::mutex> lock(mutex_);
        const auto it = entries_.find(name);
        if (it == entries_.end()) {
            ActionResult result;
            result.code = "unknown_action";
            result.error = "unknown action: " + std::string(name);
            return result;
        }
        handler = it->second.handler;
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

} // namespace gs3d::command
