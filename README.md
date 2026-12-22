# PostgreSQL 自定义镜像

本仓库使用 [pglayers](https://github.com/pglayers) 提供的 PostgreSQL 扩展层，基于 PostgreSQL 官方镜像构建集成扩展的自定义镜像，并通过 GitHub Actions 自动发布到 Docker Hub。

本仓库只负责**镜像构建、版本检测和镜像发布**。不负责数据库实例部署、容器编排、运行环境变量或数据迁移。

## 构建内容

- PostgreSQL 官方镜像作为基础镜像。
- 使用 pglayers 扩展层集成：
  - `pgvector`
  - `pg_cron`
  - `pg_stat_monitor`
- 启用 PostgreSQL contrib 扩展：
  - `pgcrypto`
  - `pg_stat_statements`
  - `pg_trgm`
  - `unaccent`
  - `citext`
- 通过 `preload.txt` 管理 PostgreSQL 启动时需要预加载的动态库。
- 通过 `init/` 中的 SQL 文件在 PostgreSQL 官方入口脚本初始化空数据目录时创建扩展。

## 仓库结构

| 文件或目录 | 用途 |
|---|---|
| `Dockerfile` | 声明 PostgreSQL 基础镜像、pglayers 扩展层及扩展文件布局 |
| `preload.txt` | `shared_preload_libraries` 的唯一维护入口 |
| `init/` | 首次初始化数据库时执行的扩展创建 SQL |
| `.github/workflows/docker-publish.yml` | 自动发现版本、检查上游 digest、构建并发布镜像 |
| `.dockerignore` | 控制 Docker 构建上下文 |

## 已集成扩展

| 扩展 | 用途 | 启用方式 |
|---|---|---|
| pgvector | 向量数据类型与向量相似度检索 | 在目标数据库执行 `CREATE EXTENSION vector;` |
| pg_cron | 在数据库内部执行定时任务 | 通过 `preload.txt` 预加载；目标数据库由 PostgreSQL 的 `cron.database_name` 参数决定 |
| pg_stat_monitor | SQL 性能统计与监控 | 通过 `preload.txt` 预加载 |
| pgcrypto | 加密、哈希及随机数据函数 | 由 `init/01-contrib.sql` 创建 |
| pg_stat_statements | SQL 语句执行统计 | 由 `init/01-contrib.sql` 创建，并通过 `preload.txt` 预加载 |
| pg_trgm | 三元组相似度与模糊检索 | 由 `init/01-contrib.sql` 创建 |
| unaccent | 去除重音符号 | 由 `init/01-contrib.sql` 创建 |
| citext | 不区分大小写的字符类型 | 由 `init/01-contrib.sql` 创建 |

### 预加载配置

`preload.txt` 当前内容：

```text
pg_cron,pg_stat_statements,pg_stat_monitor
```

只有明确要求在 PostgreSQL 启动阶段预加载的扩展库才应加入该文件。pglayers 镜像名、SQL 扩展名和动态库名可能不同，调整时应分别核对对应扩展的文档。

### 初始化 SQL

- `init/01-contrib.sql`：创建所需的 PostgreSQL contrib 扩展。
- `init/01-extensions.sql`：创建第三方扩展。
- 这些脚本由 PostgreSQL 官方入口脚本执行，只在数据目录首次初始化时运行；已有数据库不会因更新镜像而自动重新执行。

## GitHub Actions 配置

工作流使用 GitHub Actions 自动检查 PostgreSQL 官方版本和 pglayers 插件层的 digest，在检测到需要更新时构建镜像并推送到 Docker Hub。

### 1. Repository secrets

进入仓库的 **Settings → Secrets and variables → Actions → Secrets**，添加以下 Repository secrets：

| Secret | 必填 | 内容 |
|---|---|---|
| `DOCKERHUB_USERNAME` | 是 | Docker Hub 用户名或组织命名空间 |
| `DOCKERHUB_TOKEN` | 是 | Docker Hub 访问令牌；需要满足镜像读取、推送以及工作流清理标签所需的权限 |

以上凭据仅用于 GitHub Actions 登录和访问 Docker Hub，不要写入仓库文件或提交记录。

### 2. Repository variables

进入 **Settings → Secrets and variables → Actions → Variables**，按需添加以下 Repository variables：

| Variable | 必填 | 默认值 | 作用与填写方式 |
|---|---|---|---|
| `IMAGE_NAME` | 是 | 无 | Docker Hub 镜像仓库名称，只填写仓库名本身，不包含用户名/组织名、斜杠或标签。例如仓库地址为 `example/postgres-custom` 时填写 `postgres-custom`。 |
| `KEEP_MAJORS` | 否 | `3` | 自动跟踪的 PostgreSQL 官方 GA 大版本数量，填写正整数；`3` 表示自动选择最新的三个纯数字版本标签。 |
| `KEEP_SNAPSHOTS` | 否 | `5` | 每个受管理大版本保留的最新日期快照数量，填写正整数；不影响滚动标签。 |
| `CHECK_BASE_IMAGE` | 否 | `true` | 是否将 PostgreSQL 官方基础镜像 digest 变化纳入构建检查，填写 `true` 或 `false`。 |
| `DELETE_RETIRED_MAJORS` | 否 | `true` | 是否清理已退出自动跟踪范围的大版本日期快照，填写 `true` 或 `false`；不会删除已有的 `pg<版本号>` 滚动标签。 |
| `SNAPSHOT_TIMEZONE` | 否 | `Asia/Shanghai` | 日期快照标签使用的 IANA 时区，例如 `Asia/Shanghai`、`Asia/Tokyo` 或 `UTC`。 |
| `BUILD_PLATFORMS` | 否 | `linux/amd64` | Docker Buildx 构建平台。单个平台示例：`linux/amd64`；多平台使用英文逗号分隔，例如 `linux/amd64,linux/arm64`。需确保基础镜像和所有扩展层均支持目标架构。 |

除 `IMAGE_NAME` 外，其余变量均可省略，工作流会采用表中默认值。布尔值使用小写 `true` 或 `false`，数量使用正整数。修改变量后，新启动的工作流会读取新值。

### 3. 手动运行参数

在 GitHub Actions 页面选择 **PostgreSQL Image** 工作流并点击 **Run workflow**，可填写：

| 输入 | 默认值 | 作用 |
|---|---|---|
| `force_majors` | 空 | 留空时按 `KEEP_MAJORS` 自动选择最新的官方 GA 大版本；填写逗号分隔的数字版本时，只构建指定版本，例如 `19,17`。指定版本必须是 Docker Hub 当前存在的官方纯数字 GA 标签。 |
| `custom_tags` | 空 | 为本次构建添加额外标签，格式为 `major:tag`，多个映射用逗号分隔，例如 `19:pg19-staging,17:pg17-test`。 |

## 自动构建与发布规则

- **代码变更触发**：推送到 `main` 且变更涉及 `Dockerfile`、`.dockerignore`、`preload.txt`、`init/**` 或工作流文件时，启动构建流程。
- **定时检查**：工作流按每周计划运行，检查 PostgreSQL 官方基础镜像和 Dockerfile 中声明的 pglayers 插件层 digest。
- **版本选择**：默认自动选择最新的 `KEEP_MAJORS` 个纯数字 PostgreSQL 官方 GA 大版本；手动输入可以指定其他仍存在的官方数字版本。
- **按需构建**：根据上游 digest 与成功构建后的基线判断是否需要构建；只有成功推送的版本才会更新对应基线。
- **并发控制**：同一时间避免多个工作流竞争同一个日期快照标签。
- **快照清理**：按 `KEEP_SNAPSHOTS` 保留活跃大版本的日期快照；可通过 `DELETE_RETIRED_MAJORS` 控制是否清理退出跟踪范围的日期快照。

## 镜像标签

| 标签类型 | 示例 | 规则 |
|---|---|---|
| 大版本滚动标签 | `pg19` | 对应 PostgreSQL 大版本；成功构建后更新 |
| 日期快照标签 | `pg19-20261222` | 按 `SNAPSHOT_TIMEZONE` 生成；已存在时不覆盖 |
| 自定义标签 | `pg19-staging` | 通过手动运行参数 `custom_tags` 添加 |

日期快照是镜像版本标识，不是数据库备份，也不包含数据库运行时产生的数据。

## 修改与维护约定

### 新增或移除 pglayers 扩展

1. 在 `Dockerfile` 中新增或移除对应的 pglayers `FROM` stage。
2. 在最终构建阶段同步新增或移除对应的 `COPY --from`。
3. 核对扩展层是否支持目标 PostgreSQL 大版本和构建平台。
4. 如扩展要求启动预加载，将正确的动态库名加入 `preload.txt`。
5. 如需在首次初始化时创建扩展，同步调整 `init/` 中的 SQL。
6. 确认 GitHub Actions 能从 Dockerfile 中解析插件清单，不要在工作流中维护第二份插件列表。

### PostgreSQL 版本兼容

- Dockerfile 通过构建参数 `PG_MAJOR` 选择 PostgreSQL 官方基础镜像版本。
- PostgreSQL 18 及以上与 PostgreSQL 17 及以前的扩展文件布局不同，Dockerfile 分别处理两种布局。
- 新增版本或扩展时，应确认官方基础镜像和全部 pglayers 层均提供对应版本及目标架构。

## 使用已发布镜像

镜像构建成功后会发布到 Docker Hub。可在需要使用镜像的环境中拉取对应标签，例如：

```bash
docker pull <DOCKERHUB_USERNAME>/<IMAGE_NAME>:pg19
```

将占位符替换为实际 Docker Hub 命名空间和镜像仓库名。容器启动、数据库运行参数、数据持久化及数据迁移由镜像使用方根据自己的运行环境单独管理，不属于本仓库的构建流程。
