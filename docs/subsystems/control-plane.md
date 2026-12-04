# 控制面子系统（TCP JSON-RPC）

> 状态：已实现 | 源码：`native/include/control/`、`native/src/control/`

## 职责

- 在本机 `127.0.0.1` 上提供换行分隔的 JSON-RPC 2.0 服务。
- 方法面只有 `ping` 与 `actions.list / actions.describe / actions.invoke`；
  全部语义来自 `ActionRegistry`，本层不做参数翻译或动作白名单。
- 维护连接、请求队列与端点发现文件，默认关闭，启动失败不拖垮 GUI。

## 关键接口

| 接口 | 位置 | 说明 |
|---|---|---|
| `ControlPlane::start(port, error)` | `native/include/control/ControlPlane.hpp` | 监听；端口占用返回 false，不抛异常 |
| `ControlPlane::poll()` | 同上 | 工作线程每 10ms 处理待执行请求 |
| `ControlPlane::stop()` | 同上 | 置停止标志、唤醒并 join，随后关闭 socket |
| `ControlDispatcher::handle_request` | 同上 | 纯逻辑：请求行 → 响应，可单测 |
| `gs3d_engine_control_start/stop/endpoint` | `native/include/ffi/geoscatter3d_ffi.h` | 生命周期与端点 JSON |

## 方法面

```jsonc
{"jsonrpc":"2.0","id":1,"method":"ping"}
{"jsonrpc":"2.0","id":2,"method":"actions.list"}
{"jsonrpc":"2.0","id":3,"method":"actions.describe","params":{"action":"camera.input"}}
{"jsonrpc":"2.0","id":4,"method":"actions.invoke",
 "params":{"action":"render.set_point_size","params":{"size":2.25}}}
```

错误：未知方法 `-32601`；动作失败仍以 `result.ok=false` 返回（不伪装成
JSON-RPC error），便于客户端区分“通道错”与“动作被拒”。

## 数据流

```text
socket 行 → 服务器线程（select，50ms）→ inbound 队列
                                   │
                         工作线程 poll()（10ms）
                                   │
                        ControlDispatcher → ActionRegistry
                                   │
                        响应 → per-connection 出站队列 → UDP 唤醒 → 发送
```

## 状态管理

- 服务器线程独占 socket I/O；不存在跨线程同时操作同一 socket。
- `stop()` 先置标志并唤醒，join 后才关闭 socket；无“select 时关闭”路径。
- 端点发现文件默认写到模块目录的 `tmp/gs3d-control.json`
  （`{"pid","port","transport"}`），可用 `GS3D_CONTROL_ENDPOINT` 覆盖；
  `controlStop()`/引擎销毁删除，关窗/强杀会残留（见 `LESSONS.md`）。
- 初始端口来自 `GS3D_CONTROL_PORT=auto|<port>` 或显式 `control_start`；
  默认不监听。

## 依赖关系

- 依赖：`command`（动作分发）、`control/JsonRpc`、`control/Base64`、
  平台 socket（Windows `ws2_32` / POSIX）。
- 被依赖：`ffi`（启停）、`gs3d_mcp.exe`（客户端）。
- 不依赖 Vulkan；控制面不可用时 GUI 继续运行。

## 安全边界

- 只绑回环地址、无鉴权；不得改绑外网或做端口转发。
- 历史组件通道（`list_components`/`get_state`/`execute`/`toggle`/`set_value`/
  `screenshot`/`quit`）已删除，现在统一返回 `-32601`；取证走
  `frame.capture_png`。

## 已实现 / 计划

- 已实现：TCP 服务、JSON-RPC 分发、端点发现、stale endpoint 识别（facade 侧）。
- 计划：无独立路线图项。

## 验证

- `ctest -R "ControlPlane|JsonRpc"`。
- 真机：`--status` 返回 `reachable=true`、`port=6461`、`endpoint_pid=9768`
  （2026-12-04）；残留端点返回 `stale_endpoint` + `endpoint_pid`。
