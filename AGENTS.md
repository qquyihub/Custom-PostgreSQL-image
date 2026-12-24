# AGENTS.md — 工程维护约束

本仓库只用于使用 pglayers 构建 PostgreSQL 自定义镜像，并通过 GitHub Actions 发布到 Docker Hub。不要将数据库实例部署、容器编排、运行时环境变量或数据迁移流程纳入本仓库的构建职责。

## 1. 修改前检查

1. 阅读 README 和本文件。
2. 检查工作区状态，不覆盖已有修改。
3. 涉及工作流时阅读完整 workflow。
4. 涉及扩展时检查 Dockerfile 及 pglayers 对应 PostgreSQL 大版本和 CPU 架构支持情况。
5. **Dockerfile 是扩展层清单的唯一来源**；禁止在 workflow、脚本或其他配置文件中维护第二份扩展名称清单。

## 2. 新增扩展（只修改 Dockerfile）

新增扩展时，通常只需要修改 `Dockerfile`，按以下三步添加对应声明。不要为了新增扩展而修改 GitHub Actions workflow。

假设 pglayers 镜像层名称为 `pgvector`；其他扩展将名称替换为对应的 pglayers layer slug。

### 第一步：声明全局构建参数

在 Dockerfile **第一个 FROM 之前**增加：

```dockerfile
ARG PGVECTOR_IMAGE
```

所有用于 `FROM` 的镜像参数必须在第一个 `FROM` 之前声明。

### 第二步：声明 pglayers stage

在现有 pglayers stage 区域增加：

```dockerfile
FROM ${PGVECTOR_IMAGE} AS pglayer_pgvector
```

stage alias 必须严格使用 `pglayer_<layer>` 格式。layer slug 只允许小写字母、数字和下划线；该名称对应 pglayers 镜像层名称，不一定等于 SQL 中的扩展名。

### 第三步：复制扩展层

在最终镜像阶段增加：

```dockerfile
COPY --from=pglayer_pgvector / /tmp/pglayers/pgvector/
```

stage alias、构建参数和临时目录中的 layer 名称必须一一对应。

### 自动化检查流程

提交 Dockerfile 后，GitHub Actions 会自动：

1. 从所有 `FROM ... AS pglayer_<layer>` 声明中发现扩展层，不依赖手工维护的扩展清单。
2. 检查每个扩展是否同时存在对应的全局 `ARG <LAYER>_IMAGE`、`FROM` stage 和 `COPY --from`。
3. 为每个 PostgreSQL 大版本解析官方基础镜像和全部扩展层的 digest，并使用固定 digest 构建。
4. 某个版本缺少任意扩展层时，只跳过该 PostgreSQL 大版本；其他版本继续独立构建。
5. 从最终镜像中的 `.control` 文件自动发现 SQL 扩展，并在临时测试数据库中检查可用性、执行 `CREATE EXTENSION` 和读取安装版本。
6. 对 pgvector 执行额外的向量写入、相似度查询和 HNSW 索引测试。其他扩展若有专属功能，应增加对应的集成测试。

扩展清单不应写死在 workflow 中。**CI 自动发现、检查和构建只依赖 Dockerfile；新增或移除扩展不需要修改 workflow，也不要求修改其他配置文件。** README 的“已集成扩展”表格属于人工维护的说明文档，可按需同步更新，但不会影响自动发现和构建。

## 3. 移除或减少扩展

移除扩展时，只需从 Dockerfile 删除该扩展对应的三项声明：

1. 全局 `ARG <LAYER>_IMAGE`。
2. `FROM ... AS pglayer_<layer>`。
3. `COPY --from=pglayer_<layer> ...`。

同时从 README 的“已集成扩展”表格删除对应说明。不要在 workflow 中另行删除扩展名称或构建参数；工作流会根据 Dockerfile 当前内容自动重新计算扩展集合。

移除镜像中的扩展文件不会自动删除已经运行的数据库中此前创建的扩展对象。数据库对象的迁移或删除由使用该数据库的应用自行管理。

## 4. 扩展命名、依赖和运行配置

- 区分 pglayers layer slug、Dockerfile 构建参数和 SQL 扩展名；三者不一定相同。
- 检查 pglayers 对应镜像是否真实发布，并确认 PostgreSQL 大版本及目标 CPU 架构支持情况。
- 确认扩展层包含安装逻辑要求的文件布局；PG18+ 当前使用独立的 `/extensions/<layer>` 布局，必须提供 `share/extension`；PG17 及以前按扩展层原始目录结构复制。
- 检查系统库、其他扩展依赖及许可证要求。
- 需要 `shared_preload_libraries`、额外配置或服务启动参数的扩展，必须根据官方文档单独评估；不要擅自加入全局预加载配置。
- 本仓库只安装扩展文件，不在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。CI 在临时数据库中执行创建操作只是验证，不会改变发布镜像的默认行为。
- 新增扩展的专属功能测试应覆盖关键 SQL/API 行为，不要只凭 control 文件存在就认定扩展可用。

## 5. GitHub Actions 与性能约束

- 插件名称必须从 Dockerfile 动态解析；不得在 workflow 中维护第二份清单。
- 上游 digest 检查覆盖官方基础镜像（受 `CHECK_BASE_IMAGE` 控制）和全部扩展层。
- digest 基线只能在对应版本成功构建并推送后更新。
- 日期快照不得覆盖；滚动标签按既定规则更新。
- cleanup 在 Docker Hub 标签列表读取失败时必须停止破坏性清理；永远不得删除匹配 `^pg[0-9]+$` 的滚动标签。
- 保持 PostgreSQL 大版本矩阵 `fail-fast: false`，单个大版本失败不得取消其他版本。
- 验证构建与正式推送构建应共享按 PostgreSQL 大版本隔离的 BuildKit 缓存；不要为了节省时间删除扩展真实创建测试、漏洞门禁、发布后 digest 扫描、SBOM 或 Cosign 签名。
- 默认构建平台为 `linux/amd64,linux/arm64`；通过 Repository variable `BUILD_PLATFORMS` 可精确设置为 `linux/amd64`、`linux/arm64` 或 `linux/amd64,linux/arm64`。
- 仅构建 `linux/amd64` 时不需要初始化 QEMU；构建包含 `linux/arm64` 时必须初始化 QEMU。
- 多平台集成测试的容器必须显式指定 `--platform`；PostgreSQL 官方 entrypoint 初始化期间会启动仅监听 Unix socket 的临时服务，健康检查必须使用 `127.0.0.1` TCP 与 SQL 探测，不能只依赖默认 socket 的 `pg_isready`。
- Trivy 在同一 job 内只安装一次并重复使用。
- Docker Hub 登录用户名和访问令牌仅使用 GitHub Actions Repository secrets；镜像仓库名称及非敏感构建策略使用 Repository variables。
- `IMAGE_NAME` 必须由 Repository variable 提供，不得在工作流或文档中写入具体仓库名。
- 构建/验证矩阵任务仅使用 `contents: read`；`id-token: write` 仅授予非 PR 的独立签名任务，`issues: write` 仅授予独立失败报告任务。
- Pull Request 计划与构建任务不得注入 Docker Hub 用户名或访问令牌；发布/清理任务只在非 PR 可信事件运行时才读取凭据。
- 快照清理和 digest 基线晋升必须在构建与签名成功后执行；任一任务失败或取消时不得执行破坏性清理。
- 自定义标签后缀不得恰好是 8 位日期数字，以免与自动生成的 `YYYYMMDD` 快照标签发生命名冲突。
- 保持最小权限，外部输入先校验再用于 shell 操作。

## 6. 许可证与验证要求

- 新增代码或复制第三方扩展文件前，确认其许可证兼容性；本仓库的 MIT 许可证不替代第三方组件各自的许可证。
- 修改后按影响范围执行可用检查：

```bash
git diff --check
actionlint .github/workflows/docker-publish.yml
# 单平台本地构建（将两个 digest 占位符替换为构建计划解析出的真实 sha256）
docker buildx build --platform linux/amd64 --load \
  --build-arg PG_MAJOR=19 \
  --build-arg PG_BASE_IMAGE='postgres:19@sha256:<官方基础镜像digest>' \
  --build-arg PGVECTOR_IMAGE='ghcr.io/pglayers/pgx-pgvector:19@sha256:<扩展层digest>' .

# 多平台本地构建（多平台结果不能使用 --load，使用 OCI 输出）
docker buildx build --platform linux/amd64,linux/arm64 \
  --build-arg PG_MAJOR=19 \
  --build-arg PG_BASE_IMAGE='postgres:19@sha256:<官方基础镜像digest>' \
  --build-arg PGVECTOR_IMAGE='ghcr.io/pglayers/pgx-pgvector:19@sha256:<扩展层digest>' \
  --output type=oci,dest=/tmp/postgres-pg19.oci .
```

- 未实际执行的验证不得报告为通过；未完成构建或推送时不得声称镜像已发布。
