# Triage Labels

> **路径迁移提示（2026-10-26）**：本文中的 `src/...` 与 `include/...` 是当时的
> 仓库根路径；原生代码此后整体搬到 `native/` 下（现为 `native/src/`、
> `native/include/`）。本文正文按历史原样保留，不做回溯性改写。

> 状态: 历史记录 | 核对: 2026-08-14
> 项目任务跟踪已迁移至 Multica 平台（GitHub Issues 不再使用），GitHub label
> 映射表不再驱动工作流。Multica 侧对应状态: `todo` / `in_progress` /
> `in_review` / `blocked` / `done` / `backlog` / `cancelled`，由
> `multica issue status` 切换；阶段性代理任务（审查/提案）以评论交付。

下表为迁移前 GitHub Issues 时代的角色映射，仅作历史参考：

| Label in mattpocock/skills | Label in our tracker | Meaning                                   |
| -------------------------- | -------------------- | ----------------------------------------- |
| `needs-triage`             | `needs-triage`       | Maintainer needs to evaluate this issue   |
| `needs-info`               | `needs-info`         | Waiting on reporter for more information  |
| `ready-for-agent`          | `ready-for-agent`    | Fully specified, ready for an AFK agent   |
| `ready-for-human`          | `ready-for-human`    | Requires human implementation             |
| `wontfix`                  | `wontfix`            | Will not be actioned                      |

当前仓库不使用任何 GitHub label。
