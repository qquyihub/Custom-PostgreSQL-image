# AGENTS.md — 项目通用 AI Agent 规范

本文件是本仓库对所有 AI 编码代理（包括 Claude Code、Codex、Cursor、Copilot Agent 等）的**通用约束与工程事实来源**。开始修改前必须先阅读本文件，再阅读 `README.md` 和相关实现文件。

> 本文件定义“项目必须遵守什么”。Claude Code 的具体工作流程见根目录 `CLAUDE.md`。如两者出现冲突，以本文件的项目不变量和用户当前明确要求为准；发现文档与代码不一致时，先核实代码并同步修正文档，不要默默假设。

## 1. 项目目标与职责边界

本项目构建一套个人服务器环境使用的 PostgreSQL 自定义 Docker 镜像流水线：

1. GitHub 仓库保存 Dockerfile、扩展配置、初始化 SQL 和 GitHub Actions 工作流。
2. GitHub Actions 动态发现官方 PostgreSQL GA 大版本，检测官方基础镜像与 pglayers 扩展层的 digest，并构建镜像。
3. 构建完成后推送到 Docker Hub。
4. 部署环境 **只拉取已构建并推送的镜像**，再通过 Docker Compose 启动 PostgreSQL。

部署环境 不承担 Docker 镜像构建、扩展编译或插件安装工作。除非用户明确要求修改架构，否则不要把构建步骤迁移到 部署环境。

当前目标架构为 `linux/amd64`。不要擅自增加 arm64、多架构发布、其他镜像仓库或新的部署平台。

## 2. 关键文件与单一真源

| 文件 | 唯一职责 / 维护原则 |
|---|---|
| `Dockerfile` | 最终镜像的唯一构成定义；pglayers 插件清单从这里解析，不要再维护第二份插件列表 |
| `preload.txt` | `shared_preload_libraries` 库名清单；逗号分隔，不写 SQL |
| `init/01-contrib.sql` | 新建空数据目录时自动创建的 PostgreSQL contrib 扩展 |
| `init/01-extensions.sql` | 新建空数据目录时自动创建的第三方扩展 |
| `.github/workflows/docker-publish.yml` | 版本发现、digest 检测、构建矩阵、标签发布、基线晋升与快照清理的自动化定义 |
| `.env.example` | 部署环境 Compose 环境变量模板；不得放真实密码或 Token |
| `docker-compose.yml` | 部署环境 运行已发布镜像；不得在这里加入 build 指令 |
| `docker-compose.migrate.yml` | 大版本逻辑迁移时临时覆盖初始化目录 |
| `README.md` | 面向仓库使用者的部署、运维、插件管理和迁移说明 |
| `AGENTS.md` | 所有 AI Agent 必须遵守的通用工程约束 |
| `CLAUDE.md` | Claude Code 的任务执行和交接约定；不要复制本文件全文 |

修改镜像行为时，检查是否需要同步修改 README 和 AI Agent 说明。仅文档变更不应触发镜像重建。

## 3. PostgreSQL 版本选择规则

- 基础镜像必须使用 `ARG PG_MAJOR` 与 `FROM postgres:${PG_MAJOR}`，不得在 Dockerfile 或 workflow 矩阵中硬编码固定的 PG 大版本。
- `plan` job 必须分页获取 Docker Hub 官方 `library/postgres` 的 tags，跟随 `next` 直到结束；请求需带重试。
- 只接受匹配 `^[0-9]+$` 的纯数字 tag，天然排除 beta、rc、`latest` 等标签。
- 使用数值倒序排序，默认由 `KEEP_MAJORS`（当前默认 `3`）选择最新 N 个大版本。
- 手动 `force_majors` 留空时强制构建最新 N 个；填写时只构建用户指定的版本。指定版本必须是 Docker Hub 当前仍存在的官方纯数字 GA tag，可以不在最新 N 个之内。
- `KEEP_MAJORS` 控制自动滚动矩阵，不代表 Docker Hub 上可手动选择版本的上限。
- 未发现任何纯数字官方 tag 时必须让 plan 失败，不能静默生成空矩阵。

## 4. pglayers 插件与 Dockerfile 约束

### 4.1 插件清单来源

`Dockerfile` 是 pglayers 插件清单的唯一真源。当前工作流从类似下面的外部层 `FROM` 行解析插件名：

```dockerfile
FROM ghcr.io/pglayers/pgx-pgvector:${PG_MAJOR} AS pglayer_pgvector
```

新增或移除插件时，必须同步维护外部 `FROM` stage 和最终镜像中的 `COPY --from=<stage>`。不要在 workflow 中另写插件名称列表。

### 4.2 不得使用无效的动态 COPY 镜像引用

Docker 不支持在 `COPY --from=` 的外部镜像引用值中展开 `${PG_MAJOR}`。不要写：

```dockerfile
# 错误示例：不要使用
COPY --from=ghcr.io/pglayers/pgx-example:${PG_MAJOR} / / 
```

正确模式是动态 `FROM` 声明外部镜像，再通过固定 stage alias 复制：

```dockerfile
FROM ghcr.io/pglayers/pgx-example:${PG_MAJOR} AS pglayer_example
COPY --from=pglayer_example / /tmp/pglayers/example/
```

### 4.3 两种扩展布局必须保持兼容

- PG17 及以前：将插件临时目录内容复制到标准文件系统路径。
- PG18+：不能把多个插件层直接覆盖到 `/`；应分别归位到 `/extensions/<plugin>/lib` 与 `/extensions/<plugin>/share`，再扫描生成 `extension_control_path` 和 `dynamic_library_path`。
- PG18+ 路径应自动扫描，新增插件不得要求手工逐个维护路径配置。
- PG18+ 构建时应对插件层目录结构进行校验；不能静默忽略缺少必要 control 文件目录的插件层。
- 若修改空插件清单行为，必须同时检查 Dockerfile 的 PG18+ 路径扫描与 workflow 的插件清单校验，不得只改其中一处。

### 4.4 插件名称不是同一个概念

务必区分：

1. pglayers 镜像名，例如 `pgvector`；
2. SQL 扩展名，例如 `vector`；
3. `shared_preload_libraries` 动态库名，例如 `pg_cron`。

三者可能不同。新增插件前查验该插件的真实 GHCR tag、control 文件声明、库名和官方安装说明，不得根据镜像名猜 SQL 扩展名或 preload 名。

## 5. preload 与初始化 SQL 规则

- `preload.txt` 是 `shared_preload_libraries` 的唯一维护入口；逗号分隔库名，不要写 SQL、引号或 `shared_preload_libraries =`。
- 只有扩展文档明确要求或说明需要启动预加载时，才把库名加入 `preload.txt`。不是所有扩展都需要 preload。
- 当前 Dockerfile 将 `preload.txt` 转换并写入 PostgreSQL 配置；文件目前要求非空。若要支持空文件，必须同步修改 Dockerfile 校验及相关说明。
- `init/01-contrib.sql` 和 `init/01-extensions.sql` 由官方 entrypoint 在**空数据目录首次初始化时**执行。
- `CREATE EXTENSION` 是按数据库执行的；初始化脚本所在数据库之外的业务数据库，需要分别执行对应 SQL。
- 已有数据卷不会因为新镜像包含更新后的 `init/` 文件而重新执行初始化脚本。
- `postgresql.conf.sample` 的变化不会自动覆盖已有数据目录中已生成的 `postgresql.conf`。为已有 部署环境 数据卷新增 preload 或 PG18+ 扩展搜索路径时，必须检查并更新实际生效配置，再按需重启。
- `pg_cron` 专用配置只能在仍保留 pg_cron 插件时保留；移除 pg_cron 时同步检查 `cron.database_name`、`cron.host` 等专属设置。

## 6. GitHub Actions 工作流不变量

### 6.1 触发方式

- 每周 schedule：只构建 digest 有变化或没有有效基线的版本。
- push 到 `main` 且匹配 workflow `paths`：强制构建自动滚动的最新 N 个版本。
- `workflow_dispatch`：`force_majors` 留空时强制构建最新 N 个；指定时只构建指定官方 GA 大版本。
- `custom_tags` 只用于手动执行，为本次选择的 major 追加 Docker Hub 自定义标签；格式为 `major:tag`，以逗号分隔。
- 文档更新（README、AGENTS、CLAUDE）不应触发镜像构建；除非用户明确要求，否则不要把文档路径加入 push 构建触发器。

### 6.2 Digest 检测与成功基线

- 每个 major 分别检测 `postgres:<major>`（受 `CHECK_BASE_IMAGE` 控制）和 Dockerfile 中全部 pglayers 镜像层。
- Digest 指纹必须稳定：兼容单 manifest 和多平台 manifest，提取 digest，排序并组合后再计算 SHA-256；不要依赖 API 返回顺序。
- 基线按 major 单独保存；cache key 应避免覆盖不可变缓存，并使用 restore prefix 取回最近基线。
- 新 digest 先保存为 pending 状态；只有对应 major 的镜像构建和 Docker Hub 推送成功后才晋升正式基线。
- 构建失败不得更新该 major 的基线，否则后续 schedule 可能误判为无变化。
- 所有版本 digest 相同时，plan 输出 `build_majors=[]`，build job 应显示 `Skipped`；cleanup 在 plan 成功的前提下仍然运行。
- 不得为了“简化”逻辑而取消基础镜像检查、插件检查、分页、错误退出或基线延迟晋升。

### 6.3 日期与标签

- `IMAGE_NAME` 在 workflow 顶部统一配置；部署环境 `.env` 中必须与它一致。
- 禁止 `latest` 和裸数字标签。
- 标准滚动标签：`pg<major>`，成功构建可覆盖，cleanup 永远不得删除。
- 日期快照标签：`pg<major>-YYYYMMDD`；日期必须由 plan job 使用 `TZ=Asia/Shanghai date +%Y%m%d` 生成一次，再作为 output 传给所有矩阵分支。
- 同一次 workflow 的所有分支必须使用同一个 `snapshot_date`。
- 日期快照不可覆盖：构建前查询 Docker Hub；当天快照已存在时，只推滚动标签，不更新已有快照。
- 自定义标签是可变别名，不属于不可变快照；可以按用户指定更新，但禁止与 `latest`、裸数字、标准滚动标签、日期快照标签冲突。
- 不要让 metadata-action 无条件覆盖已存在的日期快照。

### 6.4 构建与架构

- 构建目标固定为 `linux/amd64`，除非用户明确要求增加架构。
- Buildx 缓存按 major 使用独立 `scope`，`cache-to` 使用 `mode=max`。
- Build job 的矩阵必须由 plan 输出通过 `fromJSON(...)` 动态生成，不得在 YAML 写死 PG17/18/19。
- 每个矩阵分支只在成功构建和推送后上传成功标记。
- 构建失败时创建/更新去重后的 GitHub Issue，检查方向至少包含对应 pglayers 大版本镜像层是否就绪。
- 所需凭据使用 GitHub Secrets：`DOCKERHUB_USERNAME`、`DOCKERHUB_TOKEN`。不得写入仓库文件、日志或镜像层。

### 6.5 清理规则

- cleanup 必须在 plan 成功后通过 `always()` 执行，即使 build job 因空矩阵而 skipped。
- Docker Hub 标签必须分页完整读取；若认证、分页或列表读取整体失败，不能继续进行破坏性清理。
- 活跃 major 的 `pg<major>-YYYYMMDD` 日期快照按日期倒序保留最近 `KEEP_SNAPSHOTS` 个（当前默认 5）。
- `DELETE_RETIRED_MAJORS=true` 时删除已退休 major 的日期快照。
- **任何情况下不得删除匹配 `^pg[0-9]+$` 的滚动标签**，包括已经退休的 major。
- 手动构建旧 major 时，本轮 cleanup 范围应包括本轮手动选择版本，避免刚创建的快照被同次运行清理。
- 自定义标签不属于快照保留范围，不得将它们误识别为日期快照或滚动标签。
- 单个标签删除失败只告警并继续；不能因此停止其他标签的清理。

## 7. 部署环境 运行与数据安全约束

- `docker-compose.yml` 只能引用已发布镜像，例如 `${DOCKERHUB_USERNAME}/${IMAGE_NAME}:${IMAGE_TAG}`；部署环境 操作是 `docker compose pull` 和 `docker compose up -d`，不要要求 部署环境 执行 `docker build`。
- 数据必须使用持久化 named volume 或用户明确配置的持久化挂载。
- 同一 PostgreSQL 大版本的小版本/扩展镜像更新通常沿用原数据卷；不得建议用 `docker compose down -v` 作为日常更新方式。
- PG18+ 官方镜像使用 `/var/lib/postgresql` 作为卷挂载根路径；PG17 及以前使用 `/var/lib/postgresql/data`。修改 `PGDATA_MOUNT` 时必须与目标大版本匹配。
- `.env`、备份 SQL、digest 暂存文件和凭据不得提交 Git。
- 默认数据库端口只绑定本机地址；如果用户要求 LAN 访问，应提醒设置 部署环境 LAN IP 和防火墙，不要默认公开暴露到公网。
- 镜像快照不是数据库备份。镜像回滚不恢复数据库内容，也不能保证已经执行扩展数据迁移的库可以安全回退。
- PostgreSQL 大版本不能直接复用旧大版本数据卷。按 README 的备份、独立新卷、逻辑恢复、验证流程迁移；迁移失败时保留旧数据卷。
- 对 `DROP EXTENSION ... CASCADE`、删除 Docker volume、清理备份等破坏性操作，必须明确说明影响并要求用户确认，不得擅自执行。

## 8. 修改任务的执行要求

1. 先检查 `git status --short`，不得覆盖或丢弃用户已有未提交修改。
2. 阅读本文件、`README.md`、目标实现文件；修改 workflow 时必须阅读完整 workflow，不要只看片段。
3. 先确认变更影响的链路：Dockerfile、插件清单解析、digest 检测、build matrix、标签、cleanup、部署环境 配置、README。
4. 保持最小改动，不要为了局部需求重写整个 workflow 或改变标签契约。
5. 新增/删除插件时同步更新 Dockerfile、`preload.txt`（仅在需要 preload 时）、相应 init SQL、插件专属配置和 README。
6. 修改工作流时，确保所有 `GITHUB_OUTPUT` / `GITHUB_ENV` 的值正确转义，外部输入通过 `env` 传递，不直接拼接进 shell 源代码；使用 `set -Eeuo pipefail` 并处理分页/API 失败。
7. 不得伪称已实际构建或推送镜像。若环境无 Docker/网络凭据，只报告实际完成的静态验证，并明确端到端验证未执行。
8. 文档中的命令必须与当前文件、Compose 服务名和变量名保持一致。不要编造当前项目不存在的脚本或 npm 命令。

## 9. 建议验证清单

根据变更范围选择执行；环境不具备某项工具时，说明未执行原因。

### 文档或普通配置变更

```bash
git diff --check
```

### Compose 变更

```bash
docker compose --env-file .env.example config
```

注意：若 `.env.example` 中是占位密码，只能验证 Compose 语法和变量展开，不能据此启动生产数据库。

### GitHub Actions 变更

```bash
actionlint .github/workflows/docker-publish.yml
```

若未安装 `actionlint`，说明未执行，不要声称通过。还应人工检查：触发器、权限、job dependencies、空矩阵、日期 output、cache restore/save、artifact、cleanup `always()` 和表达式语法。

### Dockerfile 变更

在 Docker Engine、Buildx、网络访问和所需 GHCR 镜像可用时，至少对每个受影响 major 执行本地构建验证，例如：

```bash
docker buildx build --platform linux/amd64 --build-arg PG_MAJOR=19 --progress=plain .
```

将示例 major 替换为实际验证目标。该命令未加 `--push`，用于本地构建验证；它不代表 Docker Hub 发布成功。

### 最终汇报

说明：修改了哪些文件、行为变化、实际执行过的验证、未执行的端到端步骤，以及用户后续需要完成的 GitHub/部署环境 操作。