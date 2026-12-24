# PostgreSQL 自定义镜像

本仓库使用 [pglayers](https://github.com/pglayers) 提供的 PostgreSQL 扩展层，基于 PostgreSQL 官方镜像构建集成扩展的自定义镜像，并通过 GitHub Actions 自动发布到 Docker Hub。

本仓库只负责**镜像构建、版本检测和镜像发布**。不负责数据库实例部署、容器编排、运行环境变量或数据迁移。

## 构建内容

- PostgreSQL 官方镜像作为基础镜像。
- 使用 pglayers 的 `pgvector` 扩展层，为需要向量数据类型和相似度检索的应用提供支持。
- 不自动创建数据库扩展；应用在自己的数据库中按需启用所需扩展。

## 仓库结构

| 文件或目录 | 用途 |
|---|---|
| `Dockerfile` | 声明 PostgreSQL 基础镜像、pglayers 扩展层及扩展文件布局；扩展清单唯一来源 |
| `.github/workflows/docker-publish.yml` | 自动发现扩展、检查上游 digest、构建、验证并发布镜像 |
| `AGENTS.md` | 说明扩展新增、移除及仓库自动化维护规范 |
| `LICENSE` | 本仓库 MIT 许可证 |
| `.github/dependabot.yml` | 每周检查 GitHub Actions 的 SHA 固定依赖更新 |
| `.dockerignore` | 控制 Docker 构建上下文 |

## 已集成扩展

| 扩展 | 用途 | 启用方式 |
|---|---|---|
| pgvector | 向量数据类型与向量相似度检索 | 在需要该能力的应用数据库中按需执行 `CREATE EXTENSION vector;` |

扩展层由 Dockerfile 自动声明。新增或移除扩展时，只需按 `AGENTS.md` 中的约定修改 Dockerfile 对应的全局 `ARG`、`pglayer_<layer>` stage 和 `COPY`；GitHub Actions 会自动检查声明是否完整、解析所有扩展层，并逐个 PostgreSQL 大版本验证扩展是否可用。无需修改 workflow，也无需维护第二份扩展清单。

本镜像只安装扩展文件，不在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。是否启用由具体应用及其数据库决定。

### 启用 pgvector

`pgvector` 的扩展文件已经包含在镜像中，但需要在**每个需要向量检索的数据库内单独启用**。扩展不是在整个 PostgreSQL 实例中一次性启用的。

#### 方式一：通过 1Panel 容器终端启用

1. 在 1Panel 中找到对应应用使用的 PostgreSQL 容器，进入容器终端。
2. 使用该应用数据库的用户名和数据库名连接 PostgreSQL：

   ```bash
   psql -U <数据库用户名> -d <数据库名称>
   ```

   如果 PostgreSQL 不在当前容器内，或使用了非默认连接地址和端口，请按实际情况补充 `-h <数据库地址>` 和 `-p <端口>`。

3. 在 `psql` 提示符中执行：

   ```sql
   CREATE EXTENSION IF NOT EXISTS vector;
   ```

4. 确认扩展已启用：

   ```sql
   \dx vector
   ```

   也可以使用 SQL 查询确认：

   ```sql
   SELECT extname, extversion
   FROM pg_extension
   WHERE extname = 'vector';
   ```

#### 方式二：通过应用的数据库连接工具启用

使用应用对应的数据库连接工具（例如数据库管理客户端或应用提供的 SQL 控制台），连接到**应用实际使用的数据库**，执行：

```sql
CREATE EXTENSION IF NOT EXISTS vector;
```

执行后可运行以下 SQL 验证：

```sql
SELECT extname, extversion
FROM pg_extension
WHERE extname = 'vector';
```

#### 简单功能测试（可选）

启用成功后，可以创建一个测试表并执行一次向量相似度查询：

```sql
CREATE TABLE IF NOT EXISTS vector_test (
    id bigserial PRIMARY KEY,
    embedding vector(3)
);

INSERT INTO vector_test (embedding)
VALUES
    ('[1,2,3]'),
    ('[2,3,4]'),
    ('[3,4,5]');

SELECT
    id,
    embedding,
    embedding <-> '[1,2,3]' AS distance
FROM vector_test
ORDER BY embedding <-> '[1,2,3]'
LIMIT 5;
```

测试完成后，如不再需要测试数据，可删除测试表：

```sql
DROP TABLE IF EXISTS vector_test;
```

**注意事项：**

- `CREATE EXTENSION` 必须在应用实际使用的数据库中执行；在一个数据库中启用，不会自动作用于同一 PostgreSQL 实例的其他数据库。
- 如果一个 PostgreSQL 实例中有多个应用数据库，哪个数据库需要 pgvector，就在哪个数据库中分别执行启用命令。
- 使用具有相应权限的数据库账号执行；如果遇到权限不足，请使用数据库管理员账号操作。
- 如果应用安装或迁移流程已经自动创建了 `vector` 扩展，不需要重复操作；`IF NOT EXISTS` 也可避免重复创建时报错。
- 更新镜像不会自动在已有数据库中创建扩展。扩展启用状态保存在对应数据库中。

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
| `BUILD_PLATFORMS` | 否 | `linux/amd64,linux/arm64` | Docker Buildx 构建平台。默认同时构建 `linux/amd64` 和 `linux/arm64`，发布为同一个多平台镜像标签；如需单平台镜像，将变量设为 `linux/amd64` 或 `linux/arm64`。仅支持这三种精确取值，且基础镜像与所有扩展层都必须支持所选架构。 |

除 `IMAGE_NAME` 外，其余变量均可省略，工作流会采用表中默认值。布尔值使用小写 `true` 或 `false`，数量使用正整数。修改变量后，新启动的工作流会读取新值。

### 3. 手动运行参数

在 GitHub Actions 页面选择 **PostgreSQL Image** 工作流并点击 **Run workflow**，请从 `main` 分支启动发布，再填写：

| 输入 | 默认值 | 作用 |
|---|---|---|
| `force_majors` | 空 | 留空时按 `KEEP_MAJORS` 自动选择最新的官方 GA 大版本；填写逗号分隔的数字版本时，只构建指定版本，例如 `19,17`。指定版本必须是 Docker Hub 当前存在的官方纯数字 GA 标签。 |
| `custom_tags` | 空 | 自定义标签后缀，工作流会自动组合为 `pg<版本号>-<后缀>`。例如 `force_majors=17`、`custom_tags=548` 会生成 `pg17-548`；选择多个版本时，会为每个版本生成对应标签。不能填写恰好 8 位的日期数字（YYYYMMDD），该格式保留给自动生成的不可变快照。留空则不添加自定义标签。 |

## 自动构建与发布规则

- **代码变更触发**：推送到 `main` 且变更涉及 `Dockerfile`、`.dockerignore` 或工作流文件时，启动构建流程。
- **定时检查**：工作流按每周计划运行，检查 PostgreSQL 官方基础镜像和 Dockerfile 中声明的 pglayers 插件层 digest。
- **版本选择**：默认自动选择最新的 `KEEP_MAJORS` 个纯数字 PostgreSQL 官方 GA 大版本；手动输入可以指定其他仍存在的官方数字版本。
- **按需构建**：根据上游 digest 与成功构建后的基线判断是否需要构建；只有成功推送的版本才会更新对应基线。
- **并发控制**：同一时间避免多个工作流竞争同一个日期快照标签。
- **构建缓存**：验证构建与正式推送构建共享按 PostgreSQL 大版本隔离的 BuildKit 缓存，减少同一运行中的重复编译。
- **多平台默认构建**：未设置 `BUILD_PLATFORMS` 时同时构建 `linux/amd64,linux/arm64`；可通过 Repository variable 将其覆盖为 `linux/amd64` 或 `linux/arm64`，以发布单平台镜像。工作流会校验变量值，拒绝不支持的平台组合。
- **按需初始化 QEMU**：仅构建 `linux/amd64` 时跳过 QEMU；构建包含 `linux/arm64` 时自动启用 QEMU，以便在 amd64 GitHub Runner 上验证 ARM64 镜像。
- **扫描工具复用**：每个大版本 job 只安装一次 Trivy，发布后复用同一二进制执行最终镜像扫描。
- **快照清理**：按 `KEEP_SNAPSHOTS` 保留活跃大版本的日期快照；可通过 `DELETE_RETIRED_MAJORS` 控制是否清理退出跟踪范围的日期快照。

## 镜像标签

| 标签类型 | 示例 | 规则 |
|---|---|---|
| 大版本滚动标签 | `pg19` | 对应 PostgreSQL 大版本；成功构建后更新 |
| 日期快照标签 | `pg19-20261222` | 按 `SNAPSHOT_TIMEZONE` 生成；已存在时不覆盖 |
| 自定义标签 | `pg17-548` | 通过手动运行参数 `custom_tags=548` 添加；与所选 PostgreSQL 大版本自动组合 |

日期快照是镜像版本标识，不是数据库备份，也不包含数据库运行时产生的数据。

## 供应链安全与构建防护

### GitHub Actions 固定版本

所有外部 Actions 均固定到完整 40 位提交 SHA，并保留上游版本注释。Dependabot 每周检查 GitHub Actions 更新，通过 Pull Request 提交升级，不会绕过审查直接修改工作流。

### GitHub Actions 权限隔离

- 构建、漏洞扫描和数据库集成测试任务仅具有 `contents: read`，不持有 OIDC 签名权限或 Issue 写权限。
- Pull Request 计划/验证任务不会注入 Docker Hub 用户名或访问令牌；只有可信发布任务才接收所需凭据。
- 只有非 Pull Request 的可信发布事件会运行独立的签名任务；`id-token: write` 仅授予该任务，用于 Cosign keyless 签名和 SBOM attestation。
- 工作流失败 Issue 由独立任务创建；`issues: write` 不授予构建或 PR 验证任务。
- 快照清理与 digest 基线晋升必须等待构建和签名任务成功；任何失败、取消或签名异常都会阻止删除标签和更新基线。

### 最终镜像漏洞扫描

发布前对每个目标架构构建的最终镜像执行 Trivy HIGH、CRITICAL 漏洞与敏感信息扫描，并生成该架构的 CycloneDX SBOM；发现高危敏感信息或有修复版本的 OS / 应用库 HIGH、CRITICAL 漏洞时阻断发布。推送后再按不可变 digest 对最终镜像复查。完整报告保留 OS 与 Go 等二进制组件的发现；当前仅对官方基础镜像中的 `/usr/local/bin/gosu` 设置门禁例外：Trivy 会把 gosu 所用 Go 标准库的漏洞元数据列出，但无法判断这些网络/TLS 等代码路径是否可达。该文件的发现仍完整保留在扫描报告中，必须人工审查；这不是将其标记为无漏洞。无修复版本的 OS 漏洞也保留在报告中，不会被误称为已修复。

### 上游镜像 digest 固定

Dockerfile 不再直接引用可变的 postgres:<major> 或 ghcr.io/pglayers/pgx-pgvector:<major> 标签。构建计划按每个大版本分别解析基础镜像和 Dockerfile 声明的全部扩展层 manifest digest，再把完整的 镜像名:标签@sha256:... 引用作为构建参数传入 Dockerfile。构建计划也会解析 moby/buildkit:buildx-stable-1、tonistiigi/binfmt:latest 和 docker/buildkit-syft-scanner:stable-1 的顶层 digest，并让该次工作流的所有构建 job 共用固定 digest；这些 tag 只用于解析 digest，不会直接作为实际构建依赖。Buildx CLI 固定为 v0.39.1。

CHECK_BASE_IMAGE=false 仅表示不把基础镜像 digest 变化作为定时构建触发条件；实际构建仍使用本轮解析出的 digest。

### 发布前集成测试

工作流会对每个 PostgreSQL 大版本及每个目标架构分别构建最终镜像，检查 PostgreSQL 实际大版本和 Dockerfile 中全部 pglayers 扩展层的 control 文件，启动临时数据库并逐一执行 CREATE EXTENSION；pgvector 还会执行向量写入、相似度查询和 HNSW 索引测试。容器启动时显式指定目标平台，并通过 `127.0.0.1` TCP 与 SQL 查询确认正式数据库已就绪，避免将 PostgreSQL 初始化阶段仅监听 Unix socket 的临时服务误判为可用。随后使用独立临时数据卷执行 pgbench 并发事务测试、两次停止/启动、删除并重建容器，确认数据卷中的测试数据仍可读取。任一大版本的构建、漏洞扫描、扩展测试、并发事务、重启或数据持久化测试失败，只阻止该大版本推送，不影响其他通过验证的大版本。

### SBOM、构建证明与签名

BuildKit 发布时生成 SBOM 和 provenance 证明。推送后再生成 CycloneDX SBOM，并通过 GitHub OIDC / Sigstore Cosign 对最终镜像 digest 进行 keyless 签名，同时将 CycloneDX SBOM 作为 attestation 附加到同一 digest。工作流使用 id-token: write 权限，不需要长期保存签名私钥。

本地验证示例（先安装 Cosign，并替换镜像名称和 digest）：

```bash
cosign verify --certificate-identity-regexp '^https://github.com/qquyihub/Custom-PostgreSQL-image/.github/workflows/docker-publish.yml@refs/heads/main$' --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' <DOCKERHUB_USERNAME>/<IMAGE_NAME>@sha256:<镜像摘要>

cosign verify-attestation --type cyclonedx --certificate-identity-regexp '^https://github.com/qquyihub/Custom-PostgreSQL-image/.github/workflows/docker-publish.yml@refs/heads/main$' --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' <DOCKERHUB_USERNAME>/<IMAGE_NAME>@sha256:<镜像摘要>
```

签名绑定不可变 digest，而不是可变的 pg18 标签。镜像更新后应使用新 digest 验证。

## 发布前扩展检查与独立发布

本仓库**只检查本次准备发布的版本**，不会因为本次构建而重新审计 Docker Hub 上以前发布的历史标签。历史镜像由其发布时对应的检查记录负责。

### 按 PostgreSQL 大版本独立检查

- 工作流从 Dockerfile 的所有 `pglayer_<name>` stage 自动读取本次需要的扩展层清单，不在 GitHub Actions 中维护第二份扩展列表。
- 对每个 PostgreSQL 大版本，分别解析官方基础镜像和全部 pglayers 扩展层的 manifest digest，并固定 digest 构建。
- 如果某个大版本缺少官方基础镜像或任意一个所需扩展层，只将该大版本标记为跳过，不会阻断其他大版本。
- 每个大版本单独构建最终镜像、执行漏洞与敏感信息扫描、启动临时数据库，并自动读取镜像内记录的扩展 control 文件。
- 对每个发现的扩展，检查 `pg_available_extensions`，实际执行 `CREATE EXTENSION` 并读取已安装扩展版本。若扩展无法创建，该大版本不会推送。
- 对 pgvector 额外执行向量写入、相似度查询和 HNSW 索引测试；其他新增扩展至少必须通过真实的数据库创建/加载检查。
- 通过验证的大版本独立推送自己的滚动标签和日期快照。某个大版本失败不会阻止其他通过验证的大版本推送。
- Pull Request 只执行构建、扫描和数据库功能验证，不推送 Docker Hub 镜像。

### 检查范围和结果

| 场景 | 处理方式 |
|---|---|
| PG19 所需扩展全部存在且功能测试通过 | 推送 PG19 |
| PG18 缺少任意一个所需扩展层 | 只跳过 PG18 |
| PG17 扩展文件存在，但 `CREATE EXTENSION` 失败 | 只阻止 PG17 推送 |
| 一个大版本失败，其他大版本通过 | 其他通过验证的版本仍然推送 |
| 本次没有任何版本满足条件 | 不推送任何版本 |

工作流会为每个大版本上传独立的验证报告，包含镜像构建日志、Trivy 扫描结果、扩展创建结果、数据库功能测试、pgbench 和数据卷稳定性测试。发布后的漏洞扫描、SBOM 和 Cosign 签名也在该版本自己的发布任务中按不可变 digest 执行。

当前 Dockerfile 集成 pgvector。后续新增扩展时，只要按下方约定增加 pglayers stage 和 COPY，工作流就会自动发现该层的 control 文件，并在各个大版本中逐个验证。若扩展需要额外运行配置（例如 `shared_preload_libraries`），仍需按该扩展的官方文档补充配置；自动创建测试失败时，该大版本会被安全地跳过。

## 修改与维护约定

### 新增 pglayers 扩展

本仓库通过 pglayers 提供的独立扩展镜像层集成扩展。新增扩展时，需要同时声明扩展层并将其文件复制到最终镜像；仅修改 README 或只添加 `FROM` 并不会让扩展进入最终镜像。

#### 1. 确认扩展层可用

先在 [pglayers](https://github.com/pglayers) 项目中确认目标扩展对应的镜像名称、支持的 PostgreSQL 大版本及 CPU 架构。构建计划会根据扩展名解析对应的 pglayers 镜像，并在构建时固定到实际 manifest digest，例如 `ghcr.io/pglayers/pgx-pgvector:18@sha256:<digest>`。

其他扩展应使用其实际发布的镜像名称，不要直接假设所有扩展都存在或都使用相同标签规则。还要确认该扩展是否有额外依赖，以及是否要求预加载库或其他 PostgreSQL 配置。

#### 2. 在 Dockerfile 中声明扩展层

例如，新增一个名为 `<extension>` 的扩展，先在 Dockerfile **第一个 FROM 之前的全局 ARG 区域**声明专用构建参数，再增加 stage。将 `<EXTENSION>_IMAGE` 替换为大写扩展名对应的参数，例如 pgvector 使用 `PGVECTOR_IMAGE`：

```dockerfile
ARG <EXTENSION>_IMAGE

# 在现有 stage 声明区域加入：
FROM ${<EXTENSION>_IMAGE} AS pglayer_<extension>
```

注意：所有用于 FROM 的镜像参数都必须在第一个 FROM 之前声明，不能只在后续 stage 内声明 ARG。stage alias 必须使用 `pglayer_<extension>` 格式，扩展名应与 pglayers 镜像名称中的名称一致。构建计划会从该 stage alias 解析扩展名并计算 digest。

#### 3. 将扩展文件复制到临时目录

在最终构建阶段的扩展复制区域增加一条对应的 `COPY --from`：

```dockerfile
COPY --from=pglayer_<extension> / /tmp/pglayers/<extension>/
```

其中 `<extension>` 应与 stage alias 中的名称保持一致。当前 Dockerfile 后续会统一扫描 `/tmp/pglayers/*`，并根据 PostgreSQL 大版本将扩展文件放入对应位置，因此通常不需要为新扩展再编写单独的安装命令。

**不要删除或绕过现有的通用安装逻辑。** PostgreSQL 18 及以上使用独立的 `/extensions/<extension>` 布局，并配置扩展控制文件和动态库搜索路径；PostgreSQL 17 及以前则按扩展层原有目录结构复制文件。

#### 4. 检查扩展兼容性和配置要求

- 确认新增扩展层支持工作流可能构建的 PostgreSQL 大版本和 `BUILD_PLATFORMS` 中配置的所有架构。
- 确认扩展层包含当前 Dockerfile 安装逻辑要求的文件布局。对于 PostgreSQL 18 及以上，扩展层必须提供 `share/extension` 目录。
- 检查扩展是否依赖其他系统库或 PostgreSQL 扩展；如有依赖，按 pglayers 的发布说明补齐，并验证最终镜像。
- 如果扩展要求配置 `shared_preload_libraries` 或其他运行参数，必须单独评估并在文档中说明使用者需要的配置；不要因为添加扩展层就擅自把它加入全局预加载配置。
- 不要在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。扩展文件随镜像提供，应用仍需在实际使用的数据库中按需启用。

#### 5. 更新扩展清单并验证

- 更新 README 的“已集成扩展”表格，写明扩展用途和数据库启用方式。
- 检查 GitHub Actions 是否仍能从 Dockerfile 的 `pglayer_<extension>` stage alias 中解析所有 pglayers 插件层；不要在工作流中维护第二份插件列表。
- 无需在 GitHub Actions 中维护扩展列表或手动添加构建参数。工作流会根据 `pglayer_<extension>` stage 自动生成 `<EXTENSION>_IMAGE` 构建参数，并传入对应的带 digest 镜像引用。
- 至少检查 Dockerfile 语法，并对新增扩展涉及的 PostgreSQL 版本和目标架构执行实际镜像构建。
- Dockerfile 安装阶段会自动收集所有新增扩展层提供的 `.control` 文件；发布前工作流会逐一执行 `CREATE EXTENSION` 并检查安装结果。对于有专属功能的扩展，还应在工作流中增加相应的功能测试。

#### 6. 移除扩展

移除扩展时，删除 Dockerfile 中对应的 `FROM` stage 和 `COPY --from` 指令，并同步更新 README 的扩展清单。确认没有其他扩展依赖它，再执行构建验证。移除镜像中的扩展文件不会自动从已经运行的数据库中删除此前创建的扩展对象。

### PostgreSQL 版本兼容

- Dockerfile 通过构建参数 `PG_MAJOR` 选择 PostgreSQL 官方基础镜像版本。
- PostgreSQL 18 及以上与 PostgreSQL 17 及以前的扩展文件布局不同，Dockerfile 分别处理两种布局。
- 新增版本或扩展时，应确认官方基础镜像和全部 pglayers 层均提供对应版本及目标架构。

## 使用已发布镜像

默认发布的 `pg<版本号>`、日期快照和自定义标签均为同一个多平台镜像清单。Docker 在拉取时会根据当前主机架构自动选择匹配的 `linux/amd64` 或 `linux/arm64` 镜像，不需要用户手动判断架构。

镜像构建成功后会发布到 Docker Hub。可在需要使用镜像的环境中直接拉取对应标签，例如：

```bash
docker pull <DOCKERHUB_USERNAME>/<IMAGE_NAME>:pg19
```

如需显式指定平台，也可以使用：

```bash
docker pull --platform linux/amd64 <DOCKERHUB_USERNAME>/<IMAGE_NAME>:pg19

docker pull --platform linux/arm64 <DOCKERHUB_USERNAME>/<IMAGE_NAME>:pg19
```

如果将 Repository variable `BUILD_PLATFORMS` 设置为单个平台，则该次发布的标签只包含所选架构；在不匹配的设备上拉取时，Docker 会提示没有对应平台的镜像。将变量恢复为 `linux/amd64,linux/arm64` 或删除该变量，即恢复默认多平台构建。

将占位符替换为实际 Docker Hub 命名空间和镜像仓库名。容器启动、数据库运行参数、数据持久化及数据迁移由镜像使用方根据自己的运行环境单独管理，不属于本仓库的构建流程。

## 许可证

本仓库采用 [MIT License](LICENSE)。该许可证仅适用于本仓库自身的代码、配置和文档；PostgreSQL 官方镜像、pglayers 扩展层及其他第三方组件仍分别受其各自许可证约束。
