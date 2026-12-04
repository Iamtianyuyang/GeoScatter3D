# MCP / CLI 接入子系统

> 状态：已实现 | 源码：`native/include/mcp/`、`native/src/mcp/`、
> `native/tools/gs3d_mcp.cpp`

## 职责

- 把 MCP 的 `tools/list`、`tools/call` 映射到控制面的
  `actions.list/describe/invoke`，不维护第二套动作语义。
- 作为 stdio MCP server 被 agent host spawn；同一可执行文件也是本地 CLI
  （`--status`、`--actions`、`--list-tools`、`--invoke`）。
- 负责端点发现、协议版本协商、结构化输出与残留端点识别。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `mcp::Backend::call(method, params)` | `native/include/mcp/McpFacade.hpp` | 后端抽象（真实实现走 TCP JSON-RPC） |
| `build_tools(backend, include_output_schema)` | 同上 | `actions.list` + `describe` → MCP tools |
| `Session::handle_line` | 同上 | 有状态 stdio 会话；记住协商版本 |
| `parse_endpoint` / `endpoint_stale_reason` | 同上 | 端点文件解析与残留判断 |
| `gs3d_mcp.exe --status` | `native/tools/gs3d_mcp.cpp` | 端点→TCP→actions.list 逐级自检 |
| `gs3d_mcp.exe --invoke <action> [json]` | 同上 | CLI 调动作 |

## 协议与输出

- 支持版本由新到旧（默认 `2025-06-18`）；协商到支持结构化输出的版本时，
  `tools/call` 额外返回已校验的 `structuredContent`，否则只返回 `content`。
- `inputSchema` 直接取注册表 `params_schema`；`outputSchema` 由统一信封
  形状推导，不手写第二份。
- 未注册动作返回 `isError:true` 且信封 `code=unknown_action`。
- 引擎未启动时 `tools/list` 直接失败，**不回退**到内置动作清单。

## CLI 退出码

| 码 | 含义 | 例子 |
|---|---|---|
| 0 | 动作 `ok` | `--invoke camera.reset` |
| 1 | 动作被拒绝 | `camera.ghost` → `unknown_action`；`shape:9` → `invalid_params` |
| 2 | 传输/使用错误 | 端点文件不存在、`stale_endpoint`、端口无人监听、JSON 非法 |

把“动作失败”与“通道不通”分成 1/2，脚本才不会把网络问题当产品缺陷重试。

## 数据流

```text
MCP client ──stdio JSON──▶ gs3d_mcp（Session/negotiation）
                                 │  TCP 127.0.0.1
                                 ▼
                          ControlPlane actions.*
                                 │
                           ActionRegistry
                                 │
             tools 列表 / CallToolResult（content + structuredContent）
```

## 状态管理

- `Session` 保存协商出的协议版本与是否来自客户端；无状态 `handle_line`
  仅用于一次性调用。
- 端点解析失败/残留会给出可读原因与 `searched` 路径；按 `code` 分派，
  不按错误文本匹配。
- 控制面默认关闭；MCP 不自行监听端口。

## 依赖关系

- 依赖：`mcp` facade（纯逻辑）、nlohmann/json、平台 socket；不链接引擎/
  Vulkan，避免把图形栈拖进命令行工具。
- 被依赖：agent host（MCP）、开发者脚本（CLI）。
- 语义来源：`native/include/command/ActionRegistry.hpp`。

## 已实现 / 计划

- 已实现：tools 映射、协议协商、结构化输出、CLI、端点残留识别、`--status`。
- 计划：无独立路线图项。

## 验证

- `ctest -R "McpFacade"`。
- 真机（2026-12-04）：`gs3d_mcp.exe --status` → `reachable=true`、
  `action_count=25`、`protocol_version=2025-06-18`；
  `--invoke diagnostics.get` → `ok=true` 与真实读数。
