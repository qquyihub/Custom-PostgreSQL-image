# CLAUDE.md — Claude Code 项目工作指南

你正在维护一个 PostgreSQL 自定义 Docker 镜像流水线。**开始任何任务前，先阅读根目录 `AGENTS.md`**；它是所有 AI Agent 共用的项目约束。本文件只补充 Claude Code 的工作方式、任务路由和协作流程，不重复定义标签、版本、插件、清理和数据安全规则。

## 1. 开始任务前

按顺序执行：

1. 阅读 `AGENTS.md`，遵守其中全部工程不变量。
2. 阅读 `README.md`，理解用户可见的实际部署与运维方式。
3. 检查 `git status --short` 和 `git diff`，确认用户已有未提交修改；不要覆盖、重置或清理用户工作区。
4. 根据任务阅读对应实现文件。涉及 GitHub Actions 时阅读完整 `.github/workflows/docker-publish.yml`；涉及扩展时同时阅读 `Dockerfile`、`preload.txt` 和两个 `init/*.sql`；涉及 部署环境 时阅读两个 Compose 文件和 `.env.example`。
5. 如果 README 与实现不一致，以可验证的当前实现为起点，修复时同步更新说明；不要只改文档掩盖实现缺陷。

## 2. 本项目的事实来源顺序

遇到描述不一致时，按以下方式判断：

- **工程约束和安全边界**：`AGENTS.md`。
- **当前真实构建行为**：`Dockerfile` 与 `.github/workflows/docker-publish.yml`。
- **当前真实 部署环境 运行行为**：`docker-compose.yml`、`docker-compose.migrate.yml`、`.env.example`。
- **面向操作者的流程说明**：`README.md`。
- **Claude Code 的执行方式**：本文件。

如果上游 PostgreSQL、Docker、pglayers 或 GitHub Actions 的接口/版本行为可能变化，先核实权威资料；不要凭记忆臆测 API schema、镜像 tag 或 Action 版本。没有联网能力时明确说明假设并把外部验证列为待办。

## 3. 任务路由：先定位，再最小化修改

| 用户任务 | 优先检查的文件 | 通常需要联动检查 |
|---|---|---|
| 新增 pglayers 插件 | `Dockerfile` | `preload.txt`、`init/01-extensions.sql`、README |
| 移除 pglayers 插件 | `Dockerfile` | preload、init SQL、插件专属配置、README |
| 调整官方 contrib 扩展 | `init/01-contrib.sql` | `preload.txt`（仅必要时）、README |
| 修改版本发现/手动选版本 | workflow 的 `workflow_dispatch` 和 plan | README 的输入说明、动态矩阵 |
| 修改 digest 检测 | workflow 的 plan | cache 基线晋升、运行摘要、README |
| 修改标签/自定义 tag | workflow 的 metadata 与 plan | snapshot 不覆盖、cleanup、README、部署环境 `IMAGE_TAG` 用法 |
| 修改快照保留 | workflow 的 cleanup | 活跃/退休 major、滚动标签保护、README |
| 修改 部署环境 运行方式 | 两个 Compose 文件和 `.env.example` | PG17/PG18+ 挂载路径、README |
| 修改大版本迁移 | migrate Compose 和 README | 新旧数据卷隔离、备份和初始化屏蔽 |
| 纯文档更新 | README / AGENTS / CLAUDE | 确认 workflow 的 push `paths` 不会因文档更新触发构建 |

## 4. 插件任务的标准操作步骤

新增插件时按以下顺序处理：

1. 核实 `ghcr.io/pglayers/pgx-<plugin>:<major>` 对目标 major 确实存在。不要假设每个插件都支持每个 PostgreSQL 版本。
2. 在 Dockerfile 插件层声明区增加动态 `FROM` stage。
3. 在 final stage 增加相匹配的 `COPY --from=<stage>`，复制到 `/tmp/pglayers/<plugin>/`。
4. 只有扩展要求预加载时，才把真实动态库名加入 `preload.txt`。
5. 在正确的 init SQL 文件添加真实 SQL 扩展名；如果安装方式不是 `CREATE EXTENSION`，按插件官方说明处理。
6. 检查 PG17 及以前标准布局与 PG18+ 隔离布局都能正确处理该插件。
7. 检查 Dockerfile 中是否需要插件专属配置（例如 pg_cron 设置）。
8. 更新 README 的插件示例或限制，并运行可用的静态/构建验证。

移除插件时反向操作，并区分“新数据卷不再初始化该扩展”和“已有数据库真正卸载扩展”。对于已有数据库，先查对象依赖、定时任务和每个 database 的扩展安装情况，不能只从镜像中删除文件。

## 5. GitHub Actions 修改工作流

修改 `.github/workflows/docker-publish.yml` 时，逐项验证以下问题，不要只关注 YAML 能否解析：

- Docker Hub 官方 tag 是否完整分页，`next` 是否正确终止，失败是否 fail closed。
- 纯数字 GA tag 是否经过数值排序，`KEEP_MAJORS` 是否只控制默认滚动范围。
- 手动指定 major 是否允许选择当前官方存在的旧 GA major，并对无效输入明确失败。
- 插件集合是否只从 Dockerfile 动态解析，没有出现第二份硬编码列表。
- 每个 major 的 base 与所有插件层 digest 是否都进入稳定指纹。
- cache 基线是否只在对应 major 成功推送后晋升。
- 没有变化时矩阵是否真的是空数组，build job 是否显示 Skipped。
- 快照日期是否只由 plan 生成一次，并传递给所有矩阵分支。
- 当日快照已存在时是否不会被覆盖。
- 自定义标签是否作为额外可变别名，不会覆盖保留标签，也不会被误删。
- cleanup 是否在 plan 成功后即使 build 被 skipped 也运行；列表分页失败时是否停止破坏性操作。
- `pg<major>` 滚动标签是否在所有分支和退休清理逻辑中永不删除。
- GitHub permissions 是否最小化，凭据是否仅通过 Secrets 注入。

工作流脚本中优先使用严格 shell 模式。外部输入经 `env` 注入再校验；不要把用户输入直接拼接到 `run:` 脚本正文或表达式生成的 shell 代码中。

## 6. 部署环境 与 PostgreSQL 数据安全

- 部署环境 只拉取 Docker Hub 已发布镜像，不在 部署环境 上构建。
- 同一 PostgreSQL major 更新镜像时沿用该 major 的数据卷；不要把 `down -v` 当作升级步骤。
- PG18+ 与 PG17 及以前的官方数据卷挂载根路径不同，必须核对 `.env` 的 `PGDATA_MOUNT`。
- init SQL 只在空数据目录首次初始化时执行。已有数据卷要手动启用扩展，并检查真实生效的 `postgresql.conf`。
- 大版本迁移必须使用独立新卷并通过逻辑导出/导入流程；迁移验证完成前保留旧卷。
- 删除 volume、执行 `DROP EXTENSION ... CASCADE`、清理备份或变更生产数据之前，必须先说明不可逆影响并取得用户明确确认。

## 7. 验证与工具使用

按变更范围使用可用工具，不要伪称执行了不存在的检查：

```bash
# 通用差异检查
git diff --check

# Compose 解析（使用有效的本地 .env；示例文件仅作模板）
docker compose --env-file .env.example config

# GitHub Actions 静态检查（需安装 actionlint）
actionlint .github/workflows/docker-publish.yml

# Dockerfile 本地构建验证（需 Docker/Buildx、网络和 GHCR 层可访问）
docker buildx build --platform linux/amd64 --build-arg PG_MAJOR=19 --progress=plain .
```

根据实际目标 major 重复执行构建检查。不要给生产仓库添加 `--push` 作为默认验证操作；只有用户明确要求发布，并且凭据、仓库和目标标签已确认时才发布。

若某个工具没有安装，说明该项未执行。若没有 Docker Engine、GHCR 访问或 Docker Hub 凭据，只能报告静态检查结果，不能声称镜像已构建、推送或运行。

## 8. 文档同步和回答方式

- 影响用户操作的行为变化必须同步更新 `README.md`。
- 项目全局规则变化才修改 `AGENTS.md`；Claude Code 专属流程变化才修改 `CLAUDE.md`。不要把同一段规则复制到多个文件。
- 如果工作方式改变，更新本文件时只写 Claude Code 专属差异，并在 `AGENTS.md` 中维护通用约束。
- 保持中文注释与中文运维说明；固定技术名词、命令、配置键和 tag 保留原样。
- 最终向用户汇报修改文件、功能变化、已执行验证、未执行验证，以及后续需要用户在 GitHub/Docker Hub/部署环境 完成的步骤。