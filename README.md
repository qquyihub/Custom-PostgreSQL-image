# PostgreSQL 自定义镜像

本仓库用于构建和发布集成指定 PostgreSQL 扩展的 Docker 镜像，并提供可配置的 Docker Compose 运行模板。

## 项目内容

- 基于 PostgreSQL 官方镜像构建。
- 集成 pgvector、pg_cron、pg_stat_monitor。
- 启用 PostgreSQL contrib 扩展：pgcrypto、pg_stat_statements、pg_trgm、unaccent、citext。
- 通过 `preload.txt` 管理 PostgreSQL 启动时需要加载的动态库。
- 通过 GitHub Actions 检查 PostgreSQL 官方镜像和插件层 digest，按需构建并发布镜像。
- 通过 Docker Compose 配置数据库、网络、资源限制和持久化数据卷。

## 已集成扩展

### 第三方扩展

| 扩展 | 用途 | 配置方式 |
|---|---|---|
| pgvector | 向量数据类型与向量相似度检索 | 在需要使用的数据库中执行 `CREATE EXTENSION vector;` |
| pg_cron | 在数据库内部执行定时任务 | 通过 `shared_preload_libraries` 预加载；目标数据库由 `POSTGRES_DB` 决定 |
| pg_stat_monitor | SQL 性能统计与监控 | 通过 `shared_preload_libraries` 预加载 |

### PostgreSQL contrib 扩展

| 扩展 | 用途 |
|---|---|
| pgcrypto | 加密、哈希及随机数据函数 |
| pg_stat_statements | SQL 语句执行统计 |
| pg_trgm | 三元组相似度与模糊检索 |
| unaccent | 去除重音符号 |
| citext | 不区分大小写的字符类型 |

contrib 扩展由 `init/01-contrib.sql` 初始化；第三方扩展由 `init/01-extensions.sql` 初始化。初始化脚本只会在数据目录为空、首次初始化时执行。已有数据卷不会因为更新镜像而自动重新执行这些脚本。

## 预加载配置

`preload.txt` 是 `shared_preload_libraries` 的唯一维护入口，当前内容为：

```text
pg_cron,pg_stat_statements,pg_stat_monitor
```

只有明确要求启动预加载的扩展才应加入该文件。扩展镜像名、SQL 扩展名和预加载库名可能不同，修改前应核对扩展文档。

## 配置变量

复制模板并编辑：

```bash
cp .env.example .env
```

### Docker Compose 环境变量

| 变量 | 模板值 | 未配置时默认值 | 作用 |
|---|---|---|---|
| `DOCKERHUB_USERNAME` | 空，需填写 | 无，必填 | Docker Hub 命名空间；填写与 Repository secrets 中相同的值 |
| `IMAGE_NAME` | 空，需填写 | 无，必填 | Docker Hub 镜像仓库名称；填写与 Repository variables 中相同的值 |
| `PG_MAJOR` | `19` | 仅用于记录和运维核对 | 当前运行的 PostgreSQL 大版本，不会改变已发布镜像内容 |
| `IMAGE_TAG` | `pg19` | `pg19` | 要拉取的镜像标签；可使用滚动标签、日期快照或手动发布的自定义标签 |
| `CONTAINER_NAME` | `postgres` | `postgres` | Compose 创建的容器名称 |
| `DOCKER_PLATFORM` | `linux/amd64` | `linux/amd64` | Compose 拉取和运行镜像时使用的平台 |
| `TZ` | `Asia/Shanghai` | `UTC` | 容器时区 |
| `SHM_SIZE` | `256mb` | `256mb` | 容器共享内存大小 |
| `STOP_GRACE_PERIOD` | `1m` | `1m` | 容器停止时等待 PostgreSQL 正常退出的时间 |
| `POSTGRES_USER` | `postgres` | `postgres` | 首次初始化时创建的 PostgreSQL 超级用户 |
| `POSTGRES_PASSWORD` | 空，需填写 | 无，必填 | 首次初始化数据库用户密码；不要提交到 Git |
| `POSTGRES_DB` | `postgres` | `postgres` | 首次初始化创建的默认数据库，同时作为 pg_cron 的目标数据库 |
| `POSTGRES_BIND_ADDRESS` | `127.0.0.1` | `127.0.0.1` | 宿主机端口绑定地址；默认仅本机可访问 |
| `POSTGRES_PORT` | `5432` | `5432` | 宿主机映射端口，容器内 PostgreSQL 端口固定为 5432 |
| `PGDATA_MOUNT` | `/var/lib/postgresql` | `/var/lib/postgresql` | 数据卷在容器内的挂载路径；PG18+ 使用此路径，PG17 及以前使用 `/var/lib/postgresql/data` |
| `POSTGRES_VOLUME_NAME` | `postgres_data_pg19` | `postgres_data` | Docker named volume 的实际名称；同一大版本更新时应保持不变 |

`POSTGRES_DB` 会同时传给容器环境变量，并通过 PostgreSQL 启动参数设置 `cron.database_name`。修改默认数据库时，不需要再单独维护 pg_cron 数据库名。

### GitHub Actions Repository variables

进入仓库的 `Settings → Secrets and variables → Actions → Variables`，在 **Repository variables** 中添加以下变量。

| Name | 是否必填 | 未填写时使用的值 | 作用及填写内容 |
|---|---|---|---|
| `IMAGE_NAME` | 是 | 无 | Docker Hub 中的镜像仓库名称。填写仓库名称本身，不要填写 Docker Hub 用户名/组织名、前面的斜杠或末尾的标签。它必须与部署端本地 `.env` 中的 `IMAGE_NAME` 完全一致。 |
| `KEEP_MAJORS` | 否 | `3` | 自动跟踪的 PostgreSQL 官方 GA 大版本数量。填写正整数，例如 `3` 表示自动选择官方当前最新的 3 个大版本；手动运行工作流时，也可以通过 `force_majors` 指定版本。 |
| `KEEP_SNAPSHOTS` | 否 | `5` | 每个受管理的大版本保留多少个最新日期快照标签。填写正整数，例如 `5` 表示每个大版本最多保留最近 5 个日期快照；不影响滚动标签。 |
| `CHECK_BASE_IMAGE` | 否 | `true` | 是否把 PostgreSQL 官方基础镜像的 digest 变化纳入检查。填写 `true` 或 `false`；`true` 表示基础镜像更新也可触发构建，`false` 表示只检查插件层变化。 |
| `DELETE_RETIRED_MAJORS` | 否 | `true` | 是否清理已退出自动跟踪范围的大版本日期快照。填写 `true` 或 `false`；`true` 表示清理这些旧快照，`false` 表示保留。无论此项如何设置，已有的 `pg<版本号>` 滚动标签都不会被删除。 |
| `SNAPSHOT_TIMEZONE` | 否 | `Asia/Shanghai` | 日期快照标签使用的时区，填写有效的 IANA 时区名称，例如 `Asia/Shanghai`、`Asia/Tokyo` 或 `UTC`。它决定日期标签中的年月日以及工作流摘要显示的日期。 |
| `BUILD_PLATFORMS` | 否 | `linux/amd64` | Docker Buildx 构建并发布的目标平台。填写 Buildx 支持的平台标识；单个平台如 `linux/amd64`，多个平台用英文逗号分隔，如 `linux/amd64,linux/arm64`。目标平台需要与基础镜像及所有扩展层的可用架构兼容。 |

以上变量除 `IMAGE_NAME` 外均可不创建，工作流会使用默认值。若要覆盖默认值，请在 Repository variables 中创建同名变量，并按表格要求填写；布尔值使用小写 `true` 或 `false`，数量使用正整数。

**填写时需要注意：**

- `IMAGE_NAME` 是必填项。工作流会将它与 Repository secrets 中的 Docker Hub 命名空间组合成完整镜像地址。
- `KEEP_MAJORS` 和 `KEEP_SNAPSHOTS` 只接受正整数，不要填写单位或文字。
- `CHECK_BASE_IMAGE` 和 `DELETE_RETIRED_MAJORS` 只填写 `true` 或 `false`。
- `BUILD_PLATFORMS` 的多个平台之间使用英文逗号，不要使用空格或分号。
- 修改 Repository variables 后，后续新启动的工作流会读取新值；已经运行中的工作流不会自动切换配置。

### GitHub Actions Repository secrets

进入仓库的 `Settings → Secrets and variables → Actions → Secrets`，在 **Repository secrets** 中添加以下凭据：

| Secret | 是否必填 | 填写内容 |
|---|---|---|
| `DOCKERHUB_USERNAME` | 是 | Docker Hub 登录用户名，同时作为镜像命名空间 |
| `DOCKERHUB_TOKEN` | 是 | 在 Docker Hub 创建的访问令牌；需具备读取、写入和删除标签所需的权限 |

工作流会使用这两个 Secret 完成登录、查询标签和清理过期快照。不要将凭据写入 README、工作流文件、`.env.example` 或 Git 提交记录。

**配置对应关系：**

- `DOCKERHUB_USERNAME`：在 Repository secrets 中设置；部署机器的本地 `.env` 也需要填写同一命名空间。
- `DOCKERHUB_TOKEN`：只放在 Repository secrets 中，不需要写入部署机器的 `.env`。
- `IMAGE_NAME`：在 Repository variables 中设置；部署机器的本地 `.env` 需要填写同一个镜像仓库名称。
- GitHub Actions 的 Repository secrets 和 Repository variables 不会自动传递到部署机器，部署时仍需在本地 `.env` 中配置对应值。

### 手动工作流输入

在 GitHub Actions 中手动运行工作流时可设置：

| 输入 | 默认值 | 作用 |
|---|---|---|
| `force_majors` | 空 | 留空时强制构建最新 `KEEP_MAJORS` 个官方 GA 大版本；填写逗号分隔的数字版本时只构建指定版本 |
| `custom_tags` | 空 | 可选的额外标签映射，格式为 `major:tag`，多个映射用逗号分隔 |

示例：

```text
force_majors = 19
custom_tags = 19:pg19-staging
```

工作流的定时触发时间由 workflow 文件中的 cron 表达式定义，不能通过 GitHub Variables 动态替换。

## 部署

确保 `.env.example`、`docker-compose.yml` 位于同一目录。复制并填写 `.env` 后执行：

```bash
docker compose config
docker compose pull
docker compose up -d
docker compose ps
docker compose logs -f db
```

默认仅绑定本机地址。如需其他设备访问，应将 `POSTGRES_BIND_ADDRESS` 设置为宿主机的实际内网地址，并通过防火墙限制访问来源；不要无保护地向公网开放数据库端口。

## 数据目录与大版本

- PostgreSQL 18 及以上官方镜像使用 `/var/lib/postgresql`。
- PostgreSQL 17 及以前官方镜像使用 `/var/lib/postgresql/data`。
- 同一大版本内更新镜像时保持数据卷名称和挂载路径不变。
- PostgreSQL 大版本迁移必须使用新的数据卷并执行经过验证的数据迁移流程；不要将旧大版本的数据目录直接挂载到新大版本。
- 日常更新不要使用 `docker compose down -v`，该命令会删除 Compose 管理的数据卷。

## 镜像标签

| 标签类型 | 示例 | 行为 |
|---|---|---|
| 滚动标签 | `pg19` | 同一大版本成功构建后更新 |
| 日期快照 | `pg19-20261222` | 同一日期已存在时不覆盖；按保留策略清理旧快照 |
| 自定义标签 | `pg19-staging` | 手动工作流输入创建的可变标签 |

镜像标签只标识镜像版本，不是数据库备份，也不包含数据卷中的业务数据。
