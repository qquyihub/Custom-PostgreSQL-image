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
| `Dockerfile` | 声明 digest 固定的 PostgreSQL 基础镜像、pglayers 扩展层及扩展文件布局 |
| `.github/workflows/docker-publish.yml` | 自动发现版本、检查上游 digest、构建并发布镜像 |\n| `.github/workflows/image-audit.yml` | 检查已发布镜像的 digest、软件包、漏洞、SBOM 和运行兼容性 |
| `.dockerignore` | 控制 Docker 构建上下文 |

## 已集成扩展

| 扩展 | 用途 | 启用方式 |
|---|---|---|
| pgvector | 向量数据类型与向量相似度检索 | 在需要该能力的应用数据库中按需执行 `CREATE EXTENSION vector;` |

本镜像只安装 `pgvector`，不在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。是否启用由具体应用及其数据库决定。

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
| `BUILD_PLATFORMS` | 否 | `linux/amd64` | Docker Buildx 构建平台。单个平台示例：`linux/amd64`；多平台使用英文逗号分隔，例如 `linux/amd64,linux/arm64`。需确保基础镜像和所有扩展层均支持目标架构。 |

除 `IMAGE_NAME` 外，其余变量均可省略，工作流会采用表中默认值。布尔值使用小写 `true` 或 `false`，数量使用正整数。修改变量后，新启动的工作流会读取新值。

### 3. 手动运行参数

在 GitHub Actions 页面选择 **PostgreSQL Image** 工作流并点击 **Run workflow**，可填写：

| 输入 | 默认值 | 作用 |
|---|---|---|
| `force_majors` | 空 | 留空时按 `KEEP_MAJORS` 自动选择最新的官方 GA 大版本；填写逗号分隔的数字版本时，只构建指定版本，例如 `19,17`。指定版本必须是 Docker Hub 当前存在的官方纯数字 GA 标签。 |
| `custom_tags` | 空 | 为本次构建添加额外标签，格式为 `major:tag`，多个映射用逗号分隔，例如 `19:pg19-staging,17:pg17-test`。 |

## 自动构建与发布规则

- **代码变更触发**：推送到 `main` 且变更涉及 `Dockerfile`、`.dockerignore` 或工作流文件时，启动构建流程。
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

## 供应链安全与构建防护

仓库的构建和发布流程对以下风险增加了防护：

### 1. GitHub Actions 固定到完整提交 SHA

所有第三方 Actions 均使用完整 40 位提交 SHA，而不是可变的主版本标签。每个引用保留对应的上游版本注释，方便审查和 Dependabot 更新。

Dependabot 每周检查 GitHub Actions 依赖更新，并通过 Pull Request 提交更新；不会在没有审查的情况下自动改变工作流依赖。

### 2. 对最终镜像执行漏洞扫描

每个待发布版本先在构建验证阶段扫描，再在镜像推送后按最终镜像 digest 复查。扫描器使用固定版本并校验下载校验和。

- 检查范围：HIGH、CRITICAL 漏洞。
- 发现 HIGH 或 CRITICAL 漏洞时，构建前验证或最终镜像复查失败。
- 扫描结果和详细报告会作为 Actions artifact 保存。

### 3. 构建依赖固定到镜像 digest

Dockerfile 不再直接使用可变的 \`postgres:<major>\` 和 \`ghcr.io/pglayers/pgx-pgvector:<major>\` 标签。

构建计划会先解析每个镜像的 manifest 顶层 digest，再将完整的 \`镜像名:标签@sha256:...\` 引用作为构建参数传入 Dockerfile。这样同一次构建的基础镜像和扩展层不会因为上游标签移动而改变。

\`CHECK_BASE_IMAGE=false\` 只表示不将 PostgreSQL 基础镜像 digest 变化作为定时构建触发条件；**真正构建时仍然使用本轮解析出的 digest**。

### 4. 发布前最终镜像集成测试

在推送 Docker Hub 前，工作流会对 \`BUILD_PLATFORMS\` 中配置的每个目标架构分别构建最终镜像，并执行：

- 临时 PostgreSQL 容器启动与就绪检查。
- PostgreSQL 实际大版本检查。
- \`CREATE EXTENSION vector\` 和扩展版本检查。
- 创建向量表、写入数据、创建 HNSW 索引。
- 执行向量相似度查询。
- Trivy HIGH、CRITICAL 漏洞门禁。

任一目标架构构建失败、漏洞门禁未通过或数据库集成测试失败，该版本不会进入后续推送步骤。

### 5. 镜像 SBOM、构建证明与签名

发布时 BuildKit 同时生成 SBOM 和最大模式 provenance 证明。镜像推送后，工作流按最终 digest 重新生成 CycloneDX SBOM，并使用 GitHub OIDC / Sigstore Cosign：

- 对最终镜像 digest 进行 keyless 签名。
- 将 CycloneDX SBOM 作为签名的 attestation 附加到镜像 digest。
- 保存 SBOM、扫描结果和镜像 digest 报告。

签名不依赖长期保存的私钥；工作流需要 GitHub Actions 的 \`id-token: write\` 权限。若要在本地验证，请先安装 Cosign，并将下列示例中的镜像名称和 digest 替换为实际值：

\`\`\`bash
cosign verify \\
  --certificate-identity-regexp '^https://github.com/qquyihub/pg/.github/workflows/docker-publish.yml@refs/heads/main

仓库新增 `PostgreSQL Image Audit` 工作流，用于检查**已经推送到 Docker Hub 的镜像实物**，不只检查 Dockerfile 或上游扩展层。

### 自动检查时机

- **每日定时检查**：每天 UTC 04:17 检查 `pg18` 滚动标签。
- **发布后检查**：`PostgreSQL Image` 工作流完成后，自动检查已发布的 `pg18` 标签。
- **手动检查**：进入 **Actions → PostgreSQL Image Audit → Run workflow**，输入需要检查的标签，例如 `pg18`。

手动输入只接受 `pg<数字>` 格式。当前默认目标为 PostgreSQL 18。

### 检查项目

| 检查项目 | 检查内容 |
|---|---|
| 镜像身份 | Docker Registry manifest、digest、操作系统、CPU 架构、创建时间 |
| 镜像配置 | 镜像环境变量、声明的数据卷、`PGDATA` 和 PostgreSQL 数据目录 |
| PostgreSQL 版本 | 实际执行 `postgres --version`，并核对标签对应的大版本 |
| 软件包 | Debian 软件包名称和版本清单 |
| 扩展文件 | 检查 `vector.control`、`vector.so`、PostGIS 控制文件及动态库是否存在 |
| 漏洞与敏感信息 | 使用 Trivy 检查 HIGH、CRITICAL 漏洞和镜像中的敏感信息 |
| SBOM | 生成 CycloneDX 格式的软件物料清单 |
| 实际运行 | 启动一次性 PostgreSQL 容器，检查数据库就绪状态，创建 pgvector 扩展、执行向量查询并创建 HNSW 索引 |

### 查看检查报告

1. 打开 GitHub 仓库的 **Actions** 页面。
2. 进入 **PostgreSQL Image Audit** 工作流，选择对应运行记录。
3. 在运行记录页面的 **Artifacts** 区域下载 `postgres-image-audit` 开头的检查报告。
4. 报告包含镜像 manifest、digest、镜像配置、软件包清单、扩展文件、Trivy 扫描结果、CycloneDX SBOM、数据库启动日志和 pgvector 实际运行测试结果。

检查报告保留 30 天。该工作流扫描的是已发布镜像；发现 HIGH 或 CRITICAL 漏洞时审计工作流会失败。构建发布流程另有发布前漏洞门禁和逐架构集成测试。

### 当前扩展范围说明

当前仓库的 Dockerfile 只集成 `pgvector`，没有声明 PostGIS 扩展层。因此，即使 Docker Hub 镜像仓库名称中包含 `postgis`，也不能据此认为镜像包含 PostGIS。审计会检查并记录 PostGIS 文件和可用扩展情况，但当前强制验证的是 pgvector。

## 修改与维护约定

### 新增 pglayers 扩展

本仓库通过 pglayers 提供的独立扩展镜像层集成扩展。新增扩展时，需要同时声明扩展层并将其文件复制到最终镜像；仅修改 README 或只添加 `FROM` 并不会让扩展进入最终镜像。

#### 1. 确认扩展层可用

先在 [pglayers](https://github.com/pglayers) 项目中确认目标扩展对应的镜像名称、支持的 PostgreSQL 大版本及 CPU 架构。当前 pgvector 使用的镜像名称格式为：

```dockerfile
ghcr.io/pglayers/pgx-pgvector:${PG_MAJOR}
```

其他扩展应使用其实际发布的镜像名称，不要直接假设所有扩展都存在或都使用相同标签规则。还要确认该扩展是否有额外依赖，以及是否要求预加载库或其他 PostgreSQL 配置。

#### 2. 在 Dockerfile 中声明扩展层

例如，新增一个名为 `<extension>` 的扩展，在现有 pgvector stage 后增加对应的 stage。将占位符替换为 pglayers 实际提供的扩展名称：

```dockerfile
FROM ghcr.io/pglayers/pgx-<extension>:${PG_MAJOR} AS pglayer_<extension>
```

stage alias 使用 `pglayer_<extension>` 格式，并确保名称唯一。由于 Dockerfile 的 `COPY --from` 不支持在镜像引用中展开构建参数，必须先通过独立的 `FROM` 声明扩展层。

#### 3. 将扩展文件复制到临时目录

在最终构建阶段的扩展复制区域增加一条对应的 `COPY --from`：

```dockerfile
COPY --from=pglayer_<extension> / /tmp/pglayers/<extension>/
```

其中 `<extension>` 应与上一步的扩展目录名称保持一致。当前 Dockerfile 后续会统一扫描 `/tmp/pglayers/*`，并根据 PostgreSQL 大版本将扩展文件放入对应位置，因此通常不需要为新扩展再编写单独的安装命令。

**不要删除或绕过现有的通用安装逻辑。** PostgreSQL 18 及以上使用独立的 `/extensions/<extension>` 布局，并配置扩展控制文件和动态库搜索路径；PostgreSQL 17 及以前则按扩展层原有目录结构复制文件。

#### 4. 检查扩展兼容性和配置要求

- 确认新增扩展层支持工作流可能构建的 PostgreSQL 大版本和 `BUILD_PLATFORMS` 中配置的所有架构。
- 确认扩展层包含当前 Dockerfile 安装逻辑要求的文件布局。对于 PostgreSQL 18 及以上，扩展层必须提供 `share/extension` 目录。
- 检查扩展是否依赖其他系统库或 PostgreSQL 扩展；如有依赖，按 pglayers 的发布说明补齐，并验证最终镜像。
- 如果扩展要求配置 `shared_preload_libraries` 或其他运行参数，必须单独评估并在文档中说明使用者需要的配置；不要因为添加扩展层就擅自把它加入全局预加载配置。
- 不要在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。扩展文件随镜像提供，应用仍需在实际使用的数据库中按需启用。

#### 5. 更新扩展清单并验证

- 更新 README 的“已集成扩展”表格，写明扩展用途和数据库启用方式。
- 检查 GitHub Actions 是否仍能从 Dockerfile 中解析所有 pglayers 插件层；不要在工作流中维护第二份插件列表。
- 至少检查 Dockerfile 语法，并对新增扩展涉及的 PostgreSQL 版本和目标架构执行实际镜像构建。
- 构建后进入测试数据库，按扩展官方文档执行对应的 `CREATE EXTENSION` 命令，并验证扩展功能。

#### 6. 移除扩展

移除扩展时，删除 Dockerfile 中对应的 `FROM` stage 和 `COPY --from` 指令，并同步更新 README 的扩展清单。确认没有其他扩展依赖它，再执行构建验证。移除镜像中的扩展文件不会自动从已经运行的数据库中删除此前创建的扩展对象。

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
 \\
  --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' \\
  <DOCKERHUB_USERNAME>/<IMAGE_NAME>@sha256:<镜像摘要>

cosign verify-attestation \\
  --type cyclonedx \\
  --certificate-identity-regexp '^https://github.com/qquyihub/pg/.github/workflows/docker-publish.yml@refs/heads/main

仓库新增 `PostgreSQL Image Audit` 工作流，用于检查**已经推送到 Docker Hub 的镜像实物**，不只检查 Dockerfile 或上游扩展层。

### 自动检查时机

- **每日定时检查**：每天 UTC 04:17 检查 `pg18` 滚动标签。
- **发布后检查**：`PostgreSQL Image` 工作流完成后，自动检查已发布的 `pg18` 标签。
- **手动检查**：进入 **Actions → PostgreSQL Image Audit → Run workflow**，输入需要检查的标签，例如 `pg18`。

手动输入只接受 `pg<数字>` 格式。当前默认目标为 PostgreSQL 18。

### 检查项目

| 检查项目 | 检查内容 |
|---|---|
| 镜像身份 | Docker Registry manifest、digest、操作系统、CPU 架构、创建时间 |
| 镜像配置 | 镜像环境变量、声明的数据卷、`PGDATA` 和 PostgreSQL 数据目录 |
| PostgreSQL 版本 | 实际执行 `postgres --version`，并核对标签对应的大版本 |
| 软件包 | Debian 软件包名称和版本清单 |
| 扩展文件 | 检查 `vector.control`、`vector.so`、PostGIS 控制文件及动态库是否存在 |
| 漏洞与敏感信息 | 使用 Trivy 检查 HIGH、CRITICAL 漏洞和镜像中的敏感信息 |
| SBOM | 生成 CycloneDX 格式的软件物料清单 |
| 实际运行 | 启动一次性 PostgreSQL 容器，检查数据库就绪状态，创建 pgvector 扩展、执行向量查询并创建 HNSW 索引 |

### 查看检查报告

1. 打开 GitHub 仓库的 **Actions** 页面。
2. 进入 **PostgreSQL Image Audit** 工作流，选择对应运行记录。
3. 在运行记录页面的 **Artifacts** 区域下载 `postgres-image-audit` 开头的检查报告。
4. 报告包含镜像 manifest、digest、镜像配置、软件包清单、扩展文件、Trivy 扫描结果、CycloneDX SBOM、数据库启动日志和 pgvector 实际运行测试结果。

检查报告保留 30 天。漏洞扫描会完整生成报告，但发现漏洞本身不会自动阻断工作流；镜像大版本不匹配、数据库无法启动或 pgvector 实际功能测试失败会使工作流失败。

### 当前扩展范围说明

当前仓库的 Dockerfile 只集成 `pgvector`，没有声明 PostGIS 扩展层。因此，即使 Docker Hub 镜像仓库名称中包含 `postgis`，也不能据此认为镜像包含 PostGIS。审计会检查并记录 PostGIS 文件和可用扩展情况，但当前强制验证的是 pgvector。

## 修改与维护约定

### 新增 pglayers 扩展

本仓库通过 pglayers 提供的独立扩展镜像层集成扩展。新增扩展时，需要同时声明扩展层并将其文件复制到最终镜像；仅修改 README 或只添加 `FROM` 并不会让扩展进入最终镜像。

#### 1. 确认扩展层可用

先在 [pglayers](https://github.com/pglayers) 项目中确认目标扩展对应的镜像名称、支持的 PostgreSQL 大版本及 CPU 架构。当前 pgvector 使用的镜像名称格式为：

```dockerfile
ghcr.io/pglayers/pgx-pgvector:${PG_MAJOR}
```

其他扩展应使用其实际发布的镜像名称，不要直接假设所有扩展都存在或都使用相同标签规则。还要确认该扩展是否有额外依赖，以及是否要求预加载库或其他 PostgreSQL 配置。

#### 2. 在 Dockerfile 中声明扩展层

例如，新增一个名为 `<extension>` 的扩展，在现有 pgvector stage 后增加对应的 stage。将占位符替换为 pglayers 实际提供的扩展名称：

```dockerfile
FROM ghcr.io/pglayers/pgx-<extension>:${PG_MAJOR} AS pglayer_<extension>
```

stage alias 使用 `pglayer_<extension>` 格式，并确保名称唯一。由于 Dockerfile 的 `COPY --from` 不支持在镜像引用中展开构建参数，必须先通过独立的 `FROM` 声明扩展层。

#### 3. 将扩展文件复制到临时目录

在最终构建阶段的扩展复制区域增加一条对应的 `COPY --from`：

```dockerfile
COPY --from=pglayer_<extension> / /tmp/pglayers/<extension>/
```

其中 `<extension>` 应与上一步的扩展目录名称保持一致。当前 Dockerfile 后续会统一扫描 `/tmp/pglayers/*`，并根据 PostgreSQL 大版本将扩展文件放入对应位置，因此通常不需要为新扩展再编写单独的安装命令。

**不要删除或绕过现有的通用安装逻辑。** PostgreSQL 18 及以上使用独立的 `/extensions/<extension>` 布局，并配置扩展控制文件和动态库搜索路径；PostgreSQL 17 及以前则按扩展层原有目录结构复制文件。

#### 4. 检查扩展兼容性和配置要求

- 确认新增扩展层支持工作流可能构建的 PostgreSQL 大版本和 `BUILD_PLATFORMS` 中配置的所有架构。
- 确认扩展层包含当前 Dockerfile 安装逻辑要求的文件布局。对于 PostgreSQL 18 及以上，扩展层必须提供 `share/extension` 目录。
- 检查扩展是否依赖其他系统库或 PostgreSQL 扩展；如有依赖，按 pglayers 的发布说明补齐，并验证最终镜像。
- 如果扩展要求配置 `shared_preload_libraries` 或其他运行参数，必须单独评估并在文档中说明使用者需要的配置；不要因为添加扩展层就擅自把它加入全局预加载配置。
- 不要在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。扩展文件随镜像提供，应用仍需在实际使用的数据库中按需启用。

#### 5. 更新扩展清单并验证

- 更新 README 的“已集成扩展”表格，写明扩展用途和数据库启用方式。
- 检查 GitHub Actions 是否仍能从 Dockerfile 中解析所有 pglayers 插件层；不要在工作流中维护第二份插件列表。
- 至少检查 Dockerfile 语法，并对新增扩展涉及的 PostgreSQL 版本和目标架构执行实际镜像构建。
- 构建后进入测试数据库，按扩展官方文档执行对应的 `CREATE EXTENSION` 命令，并验证扩展功能。

#### 6. 移除扩展

移除扩展时，删除 Dockerfile 中对应的 `FROM` stage 和 `COPY --from` 指令，并同步更新 README 的扩展清单。确认没有其他扩展依赖它，再执行构建验证。移除镜像中的扩展文件不会自动从已经运行的数据库中删除此前创建的扩展对象。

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
 \\
  --certificate-oidc-issuer 'https://token.actions.githubusercontent.com' \\
  <DOCKERHUB_USERNAME>/<IMAGE_NAME>@sha256:<镜像摘要>
\`\`\`

注意：签名绑定的是不可变镜像 digest，不是可变的 \`pg18\` 标签。镜像更新后应使用新 digest 验证。

## 已发布镜像检查

仓库新增 `PostgreSQL Image Audit` 工作流，用于检查**已经推送到 Docker Hub 的镜像实物**，不只检查 Dockerfile 或上游扩展层。

### 自动检查时机

- **每日定时检查**：每天 UTC 04:17 检查 `pg18` 滚动标签。
- **发布后检查**：`PostgreSQL Image` 工作流完成后，自动检查已发布的 `pg18` 标签。
- **手动检查**：进入 **Actions → PostgreSQL Image Audit → Run workflow**，输入需要检查的标签，例如 `pg18`。

手动输入只接受 `pg<数字>` 格式。当前默认目标为 PostgreSQL 18。

### 检查项目

| 检查项目 | 检查内容 |
|---|---|
| 镜像身份 | Docker Registry manifest、digest、操作系统、CPU 架构、创建时间 |
| 镜像配置 | 镜像环境变量、声明的数据卷、`PGDATA` 和 PostgreSQL 数据目录 |
| PostgreSQL 版本 | 实际执行 `postgres --version`，并核对标签对应的大版本 |
| 软件包 | Debian 软件包名称和版本清单 |
| 扩展文件 | 检查 `vector.control`、`vector.so`、PostGIS 控制文件及动态库是否存在 |
| 漏洞与敏感信息 | 使用 Trivy 检查 HIGH、CRITICAL 漏洞和镜像中的敏感信息 |
| SBOM | 生成 CycloneDX 格式的软件物料清单 |
| 实际运行 | 启动一次性 PostgreSQL 容器，检查数据库就绪状态，创建 pgvector 扩展、执行向量查询并创建 HNSW 索引 |

### 查看检查报告

1. 打开 GitHub 仓库的 **Actions** 页面。
2. 进入 **PostgreSQL Image Audit** 工作流，选择对应运行记录。
3. 在运行记录页面的 **Artifacts** 区域下载 `postgres-image-audit` 开头的检查报告。
4. 报告包含镜像 manifest、digest、镜像配置、软件包清单、扩展文件、Trivy 扫描结果、CycloneDX SBOM、数据库启动日志和 pgvector 实际运行测试结果。

检查报告保留 30 天。漏洞扫描会完整生成报告，但发现漏洞本身不会自动阻断工作流；镜像大版本不匹配、数据库无法启动或 pgvector 实际功能测试失败会使工作流失败。

### 当前扩展范围说明

当前仓库的 Dockerfile 只集成 `pgvector`，没有声明 PostGIS 扩展层。因此，即使 Docker Hub 镜像仓库名称中包含 `postgis`，也不能据此认为镜像包含 PostGIS。审计会检查并记录 PostGIS 文件和可用扩展情况，但当前强制验证的是 pgvector。

## 修改与维护约定

### 新增 pglayers 扩展

本仓库通过 pglayers 提供的独立扩展镜像层集成扩展。新增扩展时，需要同时声明扩展层并将其文件复制到最终镜像；仅修改 README 或只添加 `FROM` 并不会让扩展进入最终镜像。

#### 1. 确认扩展层可用

先在 [pglayers](https://github.com/pglayers) 项目中确认目标扩展对应的镜像名称、支持的 PostgreSQL 大版本及 CPU 架构。当前 pgvector 使用的镜像名称格式为：

```dockerfile
ghcr.io/pglayers/pgx-pgvector:${PG_MAJOR}
```

其他扩展应使用其实际发布的镜像名称，不要直接假设所有扩展都存在或都使用相同标签规则。还要确认该扩展是否有额外依赖，以及是否要求预加载库或其他 PostgreSQL 配置。

#### 2. 在 Dockerfile 中声明扩展层

例如，新增一个名为 `<extension>` 的扩展，在现有 pgvector stage 后增加对应的 stage。将占位符替换为 pglayers 实际提供的扩展名称：

```dockerfile
FROM ghcr.io/pglayers/pgx-<extension>:${PG_MAJOR} AS pglayer_<extension>
```

stage alias 使用 `pglayer_<extension>` 格式，并确保名称唯一。由于 Dockerfile 的 `COPY --from` 不支持在镜像引用中展开构建参数，必须先通过独立的 `FROM` 声明扩展层。

#### 3. 将扩展文件复制到临时目录

在最终构建阶段的扩展复制区域增加一条对应的 `COPY --from`：

```dockerfile
COPY --from=pglayer_<extension> / /tmp/pglayers/<extension>/
```

其中 `<extension>` 应与上一步的扩展目录名称保持一致。当前 Dockerfile 后续会统一扫描 `/tmp/pglayers/*`，并根据 PostgreSQL 大版本将扩展文件放入对应位置，因此通常不需要为新扩展再编写单独的安装命令。

**不要删除或绕过现有的通用安装逻辑。** PostgreSQL 18 及以上使用独立的 `/extensions/<extension>` 布局，并配置扩展控制文件和动态库搜索路径；PostgreSQL 17 及以前则按扩展层原有目录结构复制文件。

#### 4. 检查扩展兼容性和配置要求

- 确认新增扩展层支持工作流可能构建的 PostgreSQL 大版本和 `BUILD_PLATFORMS` 中配置的所有架构。
- 确认扩展层包含当前 Dockerfile 安装逻辑要求的文件布局。对于 PostgreSQL 18 及以上，扩展层必须提供 `share/extension` 目录。
- 检查扩展是否依赖其他系统库或 PostgreSQL 扩展；如有依赖，按 pglayers 的发布说明补齐，并验证最终镜像。
- 如果扩展要求配置 `shared_preload_libraries` 或其他运行参数，必须单独评估并在文档中说明使用者需要的配置；不要因为添加扩展层就擅自把它加入全局预加载配置。
- 不要在镜像构建或数据库首次启动时自动执行 `CREATE EXTENSION`。扩展文件随镜像提供，应用仍需在实际使用的数据库中按需启用。

#### 5. 更新扩展清单并验证

- 更新 README 的“已集成扩展”表格，写明扩展用途和数据库启用方式。
- 检查 GitHub Actions 是否仍能从 Dockerfile 中解析所有 pglayers 插件层；不要在工作流中维护第二份插件列表。
- 至少检查 Dockerfile 语法，并对新增扩展涉及的 PostgreSQL 版本和目标架构执行实际镜像构建。
- 构建后进入测试数据库，按扩展官方文档执行对应的 `CREATE EXTENSION` 命令，并验证扩展功能。

#### 6. 移除扩展

移除扩展时，删除 Dockerfile 中对应的 `FROM` stage 和 `COPY --from` 指令，并同步更新 README 的扩展清单。确认没有其他扩展依赖它，再执行构建验证。移除镜像中的扩展文件不会自动从已经运行的数据库中删除此前创建的扩展对象。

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
