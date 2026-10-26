#pragma once

/*
 * 语义命令层：动作注册表。
 *
 * 设计目标（见 docs/architecture-target.md §2）：动作的名称、参数 schema、
 * 执行线程亲和、成功判据与回读字段，只在这里定义一次；FFI、TCP JSON-RPC、
 * MCP、CLI 都只是把同一个请求送到 ActionRegistry::invoke()。传输层不得
 * 复制语义，也不得维护第二份动作表。
 *
 * 约定：
 * - invoke() 是唯一变更入口；任何绕过它的写路径都是缺陷。
 * - ok=true 必须由该动作声明的不变量决定，而不是「没抛异常」。
 * - 未注册的动作返回 ok=false + 明确错误，绝不静默成功。
 */

#include <nlohmann/json.hpp>

#include <cstddef>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace gs3d::command {

/// 动作必须在哪条线程上执行。main/render 亲和的命令由调用方投递到对应
/// 线程队列（例如 EngineHost::invoke），解析与网络线程只做 framing。
enum class ThreadAffinity {
    main,
    render,
    any,
};

[[nodiscard]] std::string_view to_string(ThreadAffinity affinity) noexcept;

struct ActionSpec {
    /// 全局唯一动作名，形如 "camera.input"。
    std::string name;
    /// 一行说明（MCP tools/list 与 actions.list 共用）。
    std::string summary;
    /// 参数 JSON Schema（MCP inputSchema 直接复用）。
    nlohmann::json params_schema = nlohmann::json::object();
    /// 成功回读字段的 JSON Schema。
    nlohmann::json result_schema = nlohmann::json::object();
    ThreadAffinity affinity = ThreadAffinity::main;
};

struct ActionResult {
    /// 由动作声明的不变量决定；被拒绝或未生效的变更必须为 false。
    bool ok = false;
    /// 机器可读的失败类别：unknown_action / invalid_params /
    /// unsupported_here / rejected（默认）。
    /// 传输层据此映射到各自的错误类型（Dart 异常、JSON-RPC code、MCP isError）。
    std::string code;
    /// 提交后的状态片段（before/after 至少给出 after）。
    nlohmann::json state = nullptr;
    /// 非致命告警（参数被夹取、退化路径等）。
    std::vector<std::string> warnings;
    /// 证据：截图 id、统计值等可复核产物。
    nlohmann::json evidence = nullptr;
    /// ok=false 时的错误信息。
    std::string error;
};

using ActionHandler = std::function<ActionResult(const nlohmann::json& params)>;

class ActionRegistry {
public:
    /// 注册动作。名字已存在、或 handler 为空时返回 false（不覆盖已有语义）。
    /// 只需要“声明契约而不在本宿主执行”时用 declare()。
    bool register_action(ActionSpec spec, ActionHandler handler);

    /*
     * 契约与执行分开注册（多宿主一致性的关键）。
     *
     * 名字、schema、affinity 是跨宿主必须一致的「契约」；handler 只能碰本宿主
     * 拥有的东西（引擎动作绑定 EngineHost，其他前端绑定自己的 sink）。两边
     * 分开后，新前端可以原样安装同一份 catalog，只为自己真正能做的动作
     * 绑 handler，做不了的由 invoke 统一报 unsupported_here——既不复制第二
     * 份动作表，也不把不支持当成成功。
     */
    /// 只登记契约（无 handler）。空名/重名返回 false。
    bool declare(ActionSpec spec);

    /// 给已登记的动作绑定本宿主的执行体；未登记或重复绑定返回 false。
    bool bind(std::string_view name, ActionHandler handler);

    /// 本宿主是否已经为该动作绑定了执行体。
    [[nodiscard]] bool bound(std::string_view name) const;

    [[nodiscard]] bool contains(std::string_view name) const;
    [[nodiscard]] std::size_t size() const;

    /// 动作清单：仅 name/summary/affinity，供发现端点使用。
    [[nodiscard]] nlohmann::json list() const;

    /// 单个动作的完整描述（含两份 schema）；未注册返回 null。
    [[nodiscard]] nlohmann::json describe(std::string_view name) const;

    /// 唯一执行入口。未注册 → ok=false，error="unknown action: <name>"；
    /// 只声明未绑定（契约存在但本宿主做不到）→ code="unsupported_here"。
    [[nodiscard]] ActionResult invoke(
        std::string_view name,
        const nlohmann::json& params
    );

private:
    struct Entry {
        ActionSpec spec;
        ActionHandler handler;
    };

    mutable std::mutex mutex_;
    std::map<std::string, Entry, std::less<>> entries_;
};

/// ActionResult → 统一信封 JSON（JSON-RPC result 与 MCP CallToolResult 共用）。
/// 失败时必带 code 与 error，避免调用方只好去匹配错误文本。
[[nodiscard]] nlohmann::json to_json(const ActionResult& result);

/*
 * 统一信封的 JSON Schema。
 *
 * 为什么要把它做成函数：`ActionSpec::result_schema` 必须描述 to_json() 真实
 * 吐出的结构，手写两边一定会漂。现在 schema 由信封形状推导，动作只需声明
 * 自己往 `state` / `evidence` 里写什么。
 */
/// {"type":"object","properties":...}（空属性时仍是个合法 object schema）。
[[nodiscard]] nlohmann::json object_schema(nlohmann::json properties);

/// 信封 schema：ok 必需，code/error 只在失败时出现，state/evidence 由调用方给出。
[[nodiscard]] nlohmann::json envelope_schema(
    nlohmann::json state_schema,
    nlohmann::json evidence_schema =
        nlohmann::json{{"type", nlohmann::json::array({"object", "null"})}}
);

/// 校验 state 是否符合 envelope schema 里声明的 `properties.state`。
/// 返回第一个不匹配字段的描述（无则 nullopt）；只校顶层与类型，
/// 够用来挡住“handler 改了字段名而 schema 没跟着改”这类漂移。
[[nodiscard]] std::optional<std::string> validate_envelope_state(
    const nlohmann::json& result_schema, const nlohmann::json& state
);

} // namespace gs3d::command
