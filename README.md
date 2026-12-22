# PostgreSQL 自定义镜像流水线

基于官方 `postgres:<major>`，叠加 pglayers 的 `pgvector`、`pg_cron`、`pg_stat_monitor` 三个扩展层；GitHub Actions 自动发现官方 PostgreSQL GA 大版本、检测上游 digest、构建并推送 Docker Hub；部署环境通过 Compose 拉取运行。

## 1. 仓库结构

```text
.
├── Dockerfile
├── preload.txt
├── init/
│   ├── 01-contrib.sql
│   └── 01-extensions.sql
├── .github/
│   └── workflows/
│       └── docker-publish.yml
├── AGENTS.md                  # 所有 AI 编码代理通用工程约束
├── CLAUDE.md                  # Claude Code 专用工作流程与任务指引
├── docker-compose.yml
├── docker-compose.migrate.yml
├── .env.example
├── .dockerignore
├── .gitignore
└── empty-init/
    └── .gitkeep                # 大版本迁移时作为空初始化目录挂载
```

## 1.1 AI 编码代理说明

仓库同时提供 `AGENTS.md` 和 `CLAUDE.md`，两者分工互补，避免重复维护：

| 文件 | 面向对象 | 内容职责 |
|---|---|---|
| `AGENTS.md` | 所有 AI 编码代理（Claude Code、Codex、Cursor、Copilot Agent 等） | 项目架构、文件单一真源、Dockerfile/扩展布局约束、版本与标签不变量、digest/缓存/快照规则、部署数据安全、通用验证要求 |
| `CLAUDE.md` | Claude Code | Claude Code 开始任务的读取顺序、任务到文件的路由表、插件修改步骤、workflow 专项检查清单、验证与文档同步流程 |

**使用要求：** Claude Code 开始任务时先阅读 `AGENTS.md`，再阅读 `CLAUDE.md`；其他编码代理至少阅读 `AGENTS.md`。如果实现与文档出现不一致，先检查当前 Dockerfile、workflow 和 Compose 的真实行为，再修正文档，不要按过时说明继续修改。

两份说明文件仅约束 AI 代理的工作方式，不参与 Docker 镜像构建；修改它们不会触发本工作流的镜像构建。



## 1.2 应用兼容性与 PostgreSQL 扩展

当前计划接入 PostgreSQL 的应用及扩展需求如下。这里区分 PostgreSQL 服务端扩展与应用运行时数据库驱动：

| 应用 | PostgreSQL 用途 | 本镜像需要提供的服务端扩展 |
|---|---|---|
| AFFiNE | 主数据库；AI 向量检索功能 | `pgvector`（AI 向量功能启用时） |
| Memos | 主数据库 | 无额外扩展 |
| OpenList | 主数据库 | 无额外扩展 |
| Fast Note Sync Service | 主数据库及可选独立用户数据库 | 无额外扩展 |
| Vaultwarden | 主数据库；需使用启用了 PostgreSQL 后端的应用构建 | 无额外扩展 |
| Lsky Pro+ | 主数据库 | 无额外扩展；应用容器需提供 PHP `pgsql` / `pdo_pgsql` 驱动 |

Dockerfile 已包含 pglayers 的 `pgvector` 插件层。启用 AFFiNE AI 向量功能时，需在 **AFFiNE 实际使用的数据库** 中执行：

```sql
CREATE EXTENSION IF NOT EXISTS vector;
```

PostgreSQL 扩展按数据库启用。镜像中的初始化 SQL 只会在空数据目录首次初始化时对默认数据库执行，不能据此认为其他业务数据库也已启用 `vector`。对已经存在的数据库，应逐个连接到目标数据库执行上述语句。其他列出的应用不要求为了自身运行而安装额外 PostgreSQL 服务端扩展。

本镜像当前还保留 `pg_cron`、`pg_stat_monitor`、`pg_stat_statements` 及 contrib 扩展配置。这些属于镜像已有的调度/监控/通用数据库能力，并非上述六个应用的共同依赖；除非确认不再使用，不应仅因应用接入清单而擅自移除。

## 2. GitHub 仓库配置

先在 Docker Hub 创建目标仓库，例如 `你的用户名/uyihub-postgis`（公开或私有均可），确保账号有写入权限。然后在 GitHub 仓库 `Settings -> Secrets and variables -> Actions -> Secrets` 添加：

| Secret | 内容 |
|---|---|
| `DOCKERHUB_USERNAME` | Docker Hub 用户名/命名空间 |
| `DOCKERHUB_TOKEN` | Docker Hub Personal Access Token，至少具备目标仓库读写权限 |

`GITHUB_TOKEN` 由 GitHub Actions 自动提供，无需另建 Secret。`build-push` job 显式设置 `contents: read` 和 `issues: write`（后者用于构建失败时自动创建/更新 Issue）；`plan` 与 `cleanup-snapshots` 仅需 `contents: read`。

仓库默认分支使用 `main`。工作流使用当前主版本的 GitHub Actions（checkout v7、cache v6、artifact upload v7/download v8、Docker metadata v6、Buildx v4、login v4、build-push v7、github-script v9）；建议使用 GitHub 托管的 `ubuntu-latest` runner。工作流顶部集中配置：

| 变量 | 默认值 | 说明 |
|---|---:|---|
| `IMAGE_NAME` | `uyihub-postgis` | Docker Hub 仓库名；Compose `.env` 中保持一致 |
| `KEEP_MAJORS` | `3` | 自动保留最新几个纯数字 PostgreSQL 大版本 |
| `KEEP_SNAPSHOTS` | `5` | 每个活跃大版本保留多少日期快照 |
| `CHECK_BASE_IMAGE` | `true` | 是否将 `postgres:<major>` digest 纳入检测 |
| `DELETE_RETIRED_MAJORS` | `true` | 是否删除已退出滚动矩阵的大版本日期快照 |

工作流不会创建 `latest` 或裸数字 tag。

`preload.txt` 默认顺序为 `pg_cron,pg_stat_statements,pg_stat_monitor`：pg_cron 需要在启动时预加载；当 `pg_stat_monitor` 与 `pg_stat_statements` 同时加载时，Percona 建议把 `pg_stat_monitor` 放在 `pg_stat_statements` 之后，避免统计钩子覆盖顺序影响 utility query 采集。Dockerfile 还将 `cron.host` 设为空字符串，让 pg_cron 使用 PostgreSQL 默认 Unix-domain socket 目录，避免默认通过 localhost TCP 连接时还需要额外配置密码；官方 pg_cron 文档说明这种方式需要本地 socket 的 `pg_hba.conf` 规则允许连接。不要把 TCP 的 trust 认证开放给外部网络。pg_cron 的 `cron.timezone` 默认是 GMT；需要按本地时区解释 cron 表达式时，可在 PostgreSQL 中执行 `ALTER SYSTEM SET cron.timezone = 'Asia/Shanghai';`，然后重启容器使配置生效。

## 3. 版本发现与变更检测

1. `plan` 分页读取 Docker Hub 官方 `library/postgres` 的全部 tags，每页 100 条，持续跟随 `next`。
2. 仅保留满足 `^[0-9]+$` 的纯数字 tag，按数值倒序取 `KEEP_MAJORS` 个。
3. 从 Dockerfile 的 pglayers 外部层 `FROM ghcr.io/pglayers/pgx-...:${PG_MAJOR}` 行提取插件名，不维护第二份插件列表。
4. 对 `postgres:<major>`（受 `CHECK_BASE_IMAGE` 控制）以及全部 `ghcr.io/pglayers/pgx-<plugin>:<major>` 执行 `docker manifest inspect --verbose`，用 jq 提取 manifest digest、排序、拼接后计算 SHA-256。
5. 缓存按 major 分文件保存在 `.digest-cache/pg<major>.txt`。Cache key 包含 `run_id` 和 `run_attempt`，用 `restore-keys` 找到最近基线。
6. 新指纹先放入 `.pending/`。某个 major 只有在对应镜像成功推送后，才由 `cleanup-snapshots` 将该版本 pending 文件晋升为缓存基线。构建失败时不更新该版本基线，下周会重试。
7. 所有 digest 相同时，`build_majors` 输出 `[]`，`build-push` 显示 `Skipped`；cleanup 仍运行。

### 触发方式

| 触发 | 构建策略 |
|---|---|
| 每周一 schedule | 仅构建 digest 变化或缺失基线/上游层的 major |
| push 到 main 且命中 paths | 强制构建全部当前滚动 major |
| workflow_dispatch，`force_majors` 留空 | 强制构建最新 `KEEP_MAJORS` 个官方纯数字 GA major（默认 3 个） |
| workflow_dispatch，`force_majors=19,17` | 只构建指定 major；可选择 Docker Hub 当前仍存在的任意纯数字 GA 版本，不局限最新 3 个 |
| workflow_dispatch，`custom_tags=19:pg19-staging,17:pg17-test` | 在标准滚动标签和日期快照之外，为指定 major 额外推送自定义 Docker Hub 标签 |

手动执行输入说明：

- `force_majors`：留空时自动选择最新 3 个（由 `KEEP_MAJORS` 控制）；填写 `19,17` 时只构建 PG19 和 PG17。手动指定版本允许选择不在最新 3 个中的官方纯数字 GA 大版本，例如 `16`，但必须仍能从 Docker Hub 官方 postgres 仓库查询到该数字 tag，且 pglayers 已提供所需插件层。
- `custom_tags`：可选，格式为 `major:tag`，多个映射用逗号分隔。例如 `19:pg19-staging,17:pg17-test`。每个被选中的 major 最多指定一个额外 tag。标签必须符合 Docker tag 命名规则；禁止 `latest`、裸数字、标准 `pg<major>` 滚动标签和 `pg<major>-YYYYMMDD` 日期快照标签。
- 自定义标签是可变别名，后续再次指定同一标签时会被新镜像更新；它们不属于日期快照保留策略，不会由 `cleanup-snapshots` 自动删除。标准 `pg<major>` 和日期快照始终照常生成（当天快照已存在时不会覆盖）。
- 手动构建一个不在最新 3 个中的旧 major 时，该版本会被临时加入本轮快照管理范围，避免本次运行刚推送就被清理。之后的定时运行仍按最新 3 个版本判断退休状态；若 `DELETE_RETIRED_MAJORS=true`，旧 major 日期快照可能在后续清理中删除，滚动标签永远保留。

### 手动构建的实际操作步骤

1. 打开 GitHub 仓库，进入 `Actions`，选择左侧 `PostgreSQL Image`。
2. 点击 `Run workflow`，选择目标分支（通常为 `main`）。
3. `force_majors` 留空表示强制构建最新 3 个；填写 `19` 表示只构建 PG19；填写 `19,17` 表示构建 PG19 和 PG17。不要填写 `pg19`，这里只接受官方 PostgreSQL 大版本数字。
4. `custom_tags` 是可选项。例如 `19:pg19-staging,17:pg17-test`，表示给 PG19 和 PG17 分别额外发布两个 Docker Hub 标签。只需要标准标签时留空。
5. 点击运行，等待 `plan` 和 `build-push` 完成。打开运行摘要确认目标版本、插件清单、动作原因和构建结果；只有构建成功后，才在 Docker Hub 使用对应标签。
6. 部署环境不运行构建命令。只修改运行环境中的 `.env` 中 `IMAGE_TAG`，然后执行 `docker compose pull && docker compose up -d`。

**示例：** 只构建 PG19 并发布 `pg19-staging`：

```text
force_majors = 19
custom_tags = 19:pg19-staging
```

构建成功后，部署环境可选择任一存在的标签：

```dotenv
IMAGE_TAG=pg19-staging
```

日常部署建议使用滚动标签 `pg19`；验证新扩展或新配置时可以先用自定义标签；需要回滚时使用同一 PostgreSQL 大版本的日期快照，例如 `pg19-20261215`。自定义标签是可变的，不应当作为不可变备份使用。

> 如果未来 PG20 发布纯数字 GA tag，版本发现会自动将最大三个版本切换为 20、19、18；无需修改 workflow 中的版本矩阵。

## 4. 标签规则与快照不可覆盖

| 标签 | 示例 | 行为 |
|---|---|---|
| 滚动标签 | `pg19` | 每次成功构建覆盖，永不由 cleanup 删除 |
| 日期快照 | `pg19-20261222` | 同一北京时间日期每个 major 最多创建一次，永不覆盖 |
| 手动自定义标签 | `pg19-staging` | workflow_dispatch 可选额外标签；属于可变别名，不由快照清理器管理 |

快照日期由 plan job 单次生成：`TZ=Asia/Shanghai date +%Y%m%d`，通过 job output 传给全部矩阵分支。自定义标签仅是额外的 Docker Hub 发布别名，不替代标准滚动标签和日期快照。

同一 major 在同一天重复构建时，工作流会先查询 Docker Hub：若当日快照已存在，metadata-action 只生成滚动标签，保留既有快照不动。首次构建时才双标签推送。

### 清理策略

- 活跃 major：日期快照按 `YYYYMMDD` 倒序，每个 major 保留最新 `KEEP_SNAPSHOTS` 个。
- 手动选择不在最新矩阵中的 major 时，该 major 会临时纳入本轮快照管理，避免刚生成的快照在同一次运行中被误删。
- 退出活跃矩阵的 major：`DELETE_RETIRED_MAJORS=true` 时删除其日期快照；因此手动构建旧 major 后，后续定时清理仍可能删除其旧快照。
- 所有 `pg<major>` 滚动标签都永不删除，包括已经退出活跃矩阵的旧 major。这个规则优先于“退休 major 整体清理”，避免违反滚动标签永不清理的保护要求。
- 单个标签删除失败只发 warning，不阻断其他标签的清理。

## 5. Dockerfile 布局说明

Dockerfile 中每个 pglayers 插件先通过独立的 `FROM ghcr.io/pglayers/pgx-<plugin>:${PG_MAJOR} AS pglayer_<plugin>` 声明外部构建阶段，再通过 `COPY --from=pglayer_<plugin>` 复制到 `/tmp/pglayers/<plugin>/`，不是直接全部覆盖根目录：

- PG17 及以前：将每个临时目录的内容复制到 `/`，恢复 pglayers 经典文件路径。
- PG18+：分别将 `lib/`、`share/` 放入 `/extensions/<plugin>/`，然后 `find /extensions` 自动生成 `extension_control_path` 和 `dynamic_library_path`。

这里有一个 Dockerfile 语法约束：`COPY --from=` 的值不能使用 `ARG` 拼接镜像引用，所以不能直接写 `COPY --from=ghcr.io/pglayers/pgx-foo:${PG_MAJOR}`。本方案把动态镜像引用放在 `FROM`（其支持全局 `ARG`），再用固定 stage alias 进行 `COPY`。新增插件需要增加一条外部层 `FROM` 和一条对应 `COPY`；plan 只从这些 `FROM` 行提取插件名。这样既能保持版本动态，也不会写出无法构建的 Dockerfile。PG18+ 如果像 PG17 那样把三个层直接 COPY 到 `/`，会失去扩展文件隔离。

## 6. PostgreSQL 部署

将 `docker-compose.yml` 和 `.env.example` 放在同一目录：

```bash
cp .env.example .env
```

编辑 `.env`：

- `DOCKERHUB_USERNAME`：替换为 Docker Hub 用户名。
- `IMAGE_NAME`：必须与 GitHub workflow 顶部一致。
- `PG_MAJOR`：当前实际运行的大版本，示例为 `19`，仅供运维记录和迁移时确认。
- `IMAGE_TAG`：当前部署标签，默认 `pg19`；回滚时可直接改为 `pg19-20261215`。
- `POSTGRES_PASSWORD`：换成强密码。
- `POSTGRES_BIND_ADDRESS`：默认 `127.0.0.1`。需要局域网访问时填写 服务器的局域网 IP，并在防火墙中限制来源；不要无保护暴露到公网。
- `PGDATA_MOUNT`：PG18+ 使用 `/var/lib/postgresql`；PG17 及以前使用 `/var/lib/postgresql/data`。
- `POSTGRES_VOLUME_NAME`：当前版本的数据卷名称；同一大版本更新时不变。

启动：

```bash
docker compose config
docker compose pull
docker compose up -d
docker compose ps
docker compose logs -f db
```

首次启动时官方 entrypoint 会执行 `/docker-entrypoint-initdb.d/` 下的 SQL。脚本只对空数据目录执行一次；已有数据卷不会重复执行初始化 SQL。

如手动构建时发布了自定义标签，例如 `pg19-staging`，部署环境无需构建任何内容，只需把 `.env` 中的 `IMAGE_TAG` 改为该 Docker Hub 标签：

```dotenv
IMAGE_TAG=pg19-staging
```

然后仍然只执行：

```bash
docker compose pull
docker compose up -d
```

部署环境拉取的是 GitHub Actions 已经构建并推送完成的镜像。不要在部署环境中运行 `docker build`。

## 7. 日常更新

日常小版本更新、扩展版本更新，均在同一个 PostgreSQL 大版本内完成：

```bash
docker compose pull && docker compose up -d
```

数据卷保持不变。不要为了小版本更新执行 `docker compose down -v`。

验证版本和扩展：

```bash
docker compose exec db psql -U postgres -d postgres -c 'SELECT version();'
docker compose exec db psql -U postgres -d postgres -c '\dx'
docker compose exec db psql -U postgres -d postgres -c 'SELECT extname FROM pg_extension ORDER BY 1;'
```

## 8. 回滚

将 `.env` 中的 `PG_MAJOR`、数据卷和挂载点保持不变，只将 `IMAGE_TAG` 改为同一 major 的日期快照。例如：

```dotenv
PG_MAJOR=19
IMAGE_TAG=pg19-20261215
```

然后执行：

```bash
docker compose pull && docker compose up -d
```

回滚快照应与当前运行的大版本相同。不要用 PG18 的快照挂载 PG19 数据，也不要把大版本降级当成普通镜像回滚。若新插件版本已经执行过数据库对象/数据迁移，回滚旧插件二进制也可能不兼容，需要同时评估数据库恢复点。

## 9. 插件管理：新增、减少、启用与停用

本项目把 **Dockerfile 作为 pglayers 插件清单的唯一真源**。GitHub Actions 的 `plan` job 会从 Dockerfile 中的 pglayers 外部层 `FROM` 行自动提取插件名，用于检查对应版本的 GHCR digest。因此，新增或移除 pglayers 插件时，不需要另行维护 workflow 中的插件列表。

需要区分三个名称，它们不一定相同：

| 名称 | 含义 | 示例 |
|---|---|---|
| pglayers 镜像名 | GHCR 插件层名称 | `pgvector` |
| PostgreSQL 扩展名 | `CREATE EXTENSION` 使用的名称 | `vector` |
| 预加载库名 | `shared_preload_libraries` 使用的动态库名称 | `pg_cron` |

### 9.1 新增一个 pglayers 插件

以添加一个名为 `<plugin>` 的 pglayers 插件层为例。尖括号内容是占位符，实际使用时必须替换成 pglayers 仓库中真实存在的插件名，不能原样复制。

**步骤 1：确认插件层存在且支持目标 PostgreSQL 大版本**

先检查 GHCR 是否存在以下镜像标签：

```text
ghcr.io/pglayers/pgx-<plugin>:17
ghcr.io/pglayers/pgx-<plugin>:18
ghcr.io/pglayers/pgx-<plugin>:19
```

只构建 PG19 时至少要确认 `:19` 存在；如果工作流本次构建最新三个版本，则三个版本的插件层都必须存在。缺少任一被选中版本的插件层，会导致该版本构建失败。插件层的实际支持情况以 pglayers 发布的镜像 tag 为准。

**步骤 2：编辑 Dockerfile，增加一条外部 FROM 和一条 COPY**

在现有 pglayers 外部层声明区域增加：

```dockerfile
FROM ghcr.io/pglayers/pgx-<plugin>:${PG_MAJOR} AS pglayer_<plugin>
```

在 `FROM postgres_base AS final` 后面的插件复制区域增加：

```dockerfile
COPY --from=pglayer_<plugin> / /tmp/pglayers/<plugin>/
```

注意：Docker 不支持在 `COPY --from=` 的外部镜像引用中展开 `${PG_MAJOR}`，所以必须使用“动态 `FROM` + 固定 stage alias + `COPY --from=alias`”的结构。两处的插件名和 stage alias 必须一一对应。

Dockerfile 后面的 RUN 会自动处理布局：

- PG17 及以前：把 `/tmp/pglayers/<plugin>/` 内的内容复制到根文件系统的标准路径。
- PG18+：自动将该层的 `lib/` 和 `share/` 放到 `/extensions/<plugin>/`，再扫描所有扩展目录生成 `extension_control_path` 和 `dynamic_library_path`。

PG18+ 插件层需要提供预期的 `lib/`、`share/extension/` 目录结构；如果层结构不符合要求，Dockerfile 会在构建阶段报错。

**步骤 3：根据扩展要求修改 preload.txt**

`preload.txt` 是 `shared_preload_libraries` 的维护入口，多个库名用英文逗号分隔，不要写 SQL，也不要写 `CREATE EXTENSION`。

例如，扩展文档要求预加载名为 `<library>` 的动态库时，将它加入：

```text
pg_cron,pg_stat_statements,pg_stat_monitor,<library>
```

不是每个扩展都需要预加载。只在该扩展文档明确要求或说明需要时添加；扩展层名称、SQL 扩展名和预加载库名可能不同。当前 Dockerfile 要求 `preload.txt` 非空，因此不要把文件清空。

**步骤 4：修改 init/01-extensions.sql**

增加数据库扩展名对应的 SQL：

```sql
CREATE EXTENSION IF NOT EXISTS <extension_name>;
```

`<extension_name>` 必须替换为扩展实际的 control 文件所声明的扩展名，不能盲目照抄 GHCR 镜像名。若扩展需要特殊参数、依赖项或特定安装顺序，应按该扩展的官方说明调整 SQL。

**步骤 5：提交并触发构建**

```bash
git add Dockerfile preload.txt init/01-extensions.sql
git commit -m "feat: add <plugin> extension"
git push origin main
```

push 到 `main` 且命中 workflow 的 paths 后，会强制构建当前自动滚动的最新 `KEEP_MAJORS` 个 PostgreSQL 大版本（默认 3 个）。`plan` 会自动发现新插件并在摘要中列出它；构建成功后，镜像推送到 Docker Hub。

如果只想构建一个指定版本，或新增插件尚未覆盖最新三个大版本，可到 GitHub `Actions -> PostgreSQL Image -> Run workflow` 手动执行：

| 输入 | 示例 | 结果 |
|---|---|---|
| `force_majors` 留空 | 留空 | 强制构建最新 3 个官方 GA 大版本 |
| `force_majors` 指定版本 | `19` | 只构建 PG19 |
| `force_majors` 指定多个版本 | `19,17` | 只构建 PG19 和 PG17 |
| `custom_tags` 指定额外发布标签 | `19:pg19-staging` | PG19 除标准标签外，额外推送 `pg19-staging` |

手动指定的大版本必须仍然是 Docker Hub 官方 `library/postgres` 当前存在的纯数字 tag；并且该版本所有 Dockerfile 中声明的 pglayers 层都必须存在。

### 9.2 减少或移除一个 pglayers 插件

减少插件时，必须同步清理 Dockerfile、预加载配置和初始化 SQL，避免新镜像缺少动态库，但数据库配置仍然尝试加载它。

**步骤 1：从 Dockerfile 删除该插件的两行**

删除对应外部层声明，例如：

```dockerfile
FROM ghcr.io/pglayers/pgx-<plugin>:${PG_MAJOR} AS pglayer_<plugin>
```

同时删除最终镜像阶段对应的复制行：

```dockerfile
COPY --from=pglayer_<plugin> / /tmp/pglayers/<plugin>/
```

两行必须一起删除。只删 COPY 会留下无用外部构建阶段；只删 FROM 会导致 `COPY --from` 找不到 stage。

**步骤 2：从 preload.txt 删除对应预加载库名**

例如删除 `pg_cron` 时，将：

```text
pg_cron,pg_stat_statements,pg_stat_monitor
```

改为：

```text
pg_stat_statements,pg_stat_monitor
```

只删除目标库名及相邻多余逗号，不要误删仍然需要的其他库。否则 PostgreSQL 启动时可能因找不到动态库而失败。

**步骤 3：从 init SQL 删除对应的 CREATE EXTENSION**

例如移除 pgvector 时，从 `init/01-extensions.sql` 删除：

```sql
CREATE EXTENSION IF NOT EXISTS vector;
```

**步骤 4：清理该插件专属配置**

如果移除的是 `pg_cron`，还应从 Dockerfile 的 RUN 配置段删除以下两行，避免在不再安装 pg_cron 时继续写入无用的 cron 配置：

```dockerfile
printf "cron.database_name = 'postgres'\n" >> /usr/share/postgresql/postgresql.conf.sample; \
printf "cron.host = ''\n" >> /usr/share/postgresql/postgresql.conf.sample; \
```

如果仍保留 pg_cron，则不要删除这两行。其他插件也应检查 Dockerfile 是否存在该插件专用的配置项，并同步移除。

**步骤 5：提交并重新构建**

```bash
git add Dockerfile preload.txt init/
git commit -m "chore: remove <plugin> extension"
git push origin main
```

push 到 `main` 后会强制重建当前最新三个滚动大版本。plan 的插件清单会自动减少，不再检查被移除插件的 GHCR digest。

> 当前 Dockerfile 和 plan 都要求至少保留一个 pglayers 插件层：PG18+ 构建逻辑需要扫描到至少一个 `share/extension` 目录，plan 也会在找不到任何 pglayers 外部层时主动失败。因此，本版本支持从多个插件中移除一部分，但不支持将 pglayers 插件全部清空。若确实需要纯官方 PostgreSQL 镜像，应另行调整 Dockerfile 的 PG18+ 空扩展路径处理和 plan 的空插件清单校验。

### 9.3 已经运行的 PostgreSQL 数据库如何启用新增插件

`/docker-entrypoint-initdb.d/` 中的 SQL 只在数据卷第一次初始化、数据目录为空时执行。**已有数据卷拉取新镜像后，不会自动重新执行 init SQL。**

因此，新增插件后，还需要执行以下步骤：

1. 确认 Docker Hub 上对应 `pg<major>` 或自定义标签已经构建成功。
2. 将 部署环境 `.env` 中的 `IMAGE_TAG` 改为目标标签，然后执行 `docker compose pull && docker compose up -d`。
3. 对需要加入的 `shared_preload_libraries`，确认新镜像的实际配置已经生效；必要时检查并更新现有数据目录中的 `postgresql.conf`，然后重启 PostgreSQL。
4. 在需要使用该扩展的每个数据库中执行 `CREATE EXTENSION`。例如：

   ```bash
   docker compose exec db psql -U postgres -d postgres \
     -c 'CREATE EXTENSION IF NOT EXISTS vector;'
   ```

   如果业务数据库不是 `postgres`，应把 `-d postgres` 换成实际数据库名，并在每个需要启用扩展的数据库分别执行。

验证扩展：

```bash
docker compose exec db psql -U postgres -d postgres -c '\dx'
docker compose exec db psql -U postgres -d postgres -c "SHOW shared_preload_libraries;"
```

升级已有扩展版本时，是否需要 `ALTER EXTENSION ... UPDATE` 取决于扩展是否提供升级脚本；新镜像不会自动替你迁移所有扩展对象。

### 9.4 已经运行的 PostgreSQL 数据库如何停用/移除插件

从镜像中移除文件，不等于从现有数据库中卸载扩展。应先在数据库层处理，再发布不包含该插件的新镜像：

1. 检查哪些数据库安装了该扩展，以及业务对象是否依赖它：

   ```sql
   SELECT current_database(), extname, extversion
   FROM pg_extension
   ORDER BY extname;
   ```

   在每个业务数据库分别检查，因为 PostgreSQL 扩展是按数据库安装的。
2. 先停用或迁移依赖该扩展的业务对象、函数、索引和作业。对于 pg_cron，还应检查并清理 `cron.job` 中不再需要的定时任务。
3. 在每个已安装该扩展的数据库中执行 `DROP EXTENSION`。先尝试不带 `CASCADE` 的方式，让 PostgreSQL 在存在依赖时拒绝删除：

   ```sql
   DROP EXTENSION IF EXISTS <extension_name>;
   ```

   只有确认依赖对象也应一并删除、且已完成备份后，才考虑 `DROP EXTENSION ... CASCADE`。`CASCADE` 可能连带删除依赖该扩展的对象，不能作为默认操作。
4. 按 9.2 节从 Dockerfile、`preload.txt`、初始化 SQL 和插件专属配置中移除该插件，然后 push 构建。
5. 部署环境拉取新镜像并重建容器：

   ```bash
   docker compose pull && docker compose up -d
   ```

如果先移除镜像中的动态库，却没有先处理数据库里仍然安装的扩展，数据库对象在被调用、恢复或升级时可能因找不到库文件而报错。请先确认业务不再依赖该扩展，再移除镜像层。

### 9.5 减少 PostgreSQL 官方 contrib 扩展

`init/01-contrib.sql` 中的 `pgcrypto`、`pg_stat_statements`、`pg_trgm`、`unaccent`、`citext` 与 pglayers 第三方插件不同：它们不对应 Dockerfile 中的 `ghcr.io/pglayers/pgx-*` 层。

如果只是不想在新建数据库时自动启用某个 contrib 扩展：

1. 从 `init/01-contrib.sql` 删除对应的 `CREATE EXTENSION` 行。
2. 如果移除的是 `pg_stat_statements`，还要从 `preload.txt` 删除 `pg_stat_statements`。其他 contrib 扩展只有在其文档要求预加载时才需要调整 `preload.txt`。
3. 提交并 push，触发镜像重建。

如果现有 PostgreSQL 数据库已经安装了该扩展，还需要先在每个数据库中检查依赖并执行 `DROP EXTENSION IF EXISTS <extension_name>;`，再部署新配置。与 pglayers 插件不同，移除 contrib 的初始化 SQL 不需要删除 Dockerfile 中的 `FROM` 或 `COPY` 行，因为它本来就不是独立 pglayers 镜像层。

从 `01-contrib.sql` 删除一行只会阻止未来空数据卷初始化时自动创建该扩展，不会从官方 PostgreSQL 镜像中卸载 contrib 文件，也不会自动卸载已有数据库里的扩展对象。

## 10. PostgreSQL 大版本迁移

PostgreSQL 大版本升级不能直接把旧数据卷挂给新大版本镜像。这里采用 `pg_dumpall` 逻辑迁移。

### 10.1 导出旧实例

```bash
docker compose exec -T db pg_dumpall -U postgres > pg_dumpall-$(date +%Y%m%d-%H%M%S).sql
```

确认 SQL 文件大小合理，并妥善保存。`pg_dumpall` 包含角色和所有数据库的逻辑导出。

### 10.2 为新大版本准备独立数据卷

修改 `.env`，示例从 PG19 迁移到 PG20：

```dotenv
PG_MAJOR=20
IMAGE_TAG=pg20
PGDATA_MOUNT=/var/lib/postgresql
POSTGRES_VOLUME_NAME=postgres_data_pg20
```

旧卷 `postgres_data_pg19` 不删除，便于迁移失败时重新切回旧容器和旧数据。

### 10.3 屏蔽首次初始化扩展 SQL并启动空库

`pg_dumpall` 备份中可能包含 `CREATE EXTENSION`。新镜像内置的 init SQL 若先创建同名扩展，恢复时会发生重复创建冲突。因此迁移时临时使用空目录覆盖 `/docker-entrypoint-initdb.d`：

```bash
mkdir -p empty-init
# 确认 empty-init 为空；仓库中的 empty-init/.gitkeep 只是占位文件，不会执行 SQL。
docker compose -f docker-compose.yml -f docker-compose.migrate.yml up -d
```

PG18+ 官方镜像的数据卷挂载点是 `/var/lib/postgresql`，而 PG17 及以前是 `/var/lib/postgresql/data`。按新大版本设置 `PGDATA_MOUNT`，不要沿用错误挂载点。

### 10.4 导入

```bash
docker compose -f docker-compose.yml -f docker-compose.migrate.yml exec -T db \\
  psql -v ON_ERROR_STOP=1 -U postgres -d postgres < pg_dumpall-YYYYMMDD-HHMMSS.sql
```

确认角色、数据库、业务表和扩展都已恢复。

### 10.5 切回常规 Compose

```bash
docker compose -f docker-compose.yml -f docker-compose.migrate.yml down
docker compose up -d
```
