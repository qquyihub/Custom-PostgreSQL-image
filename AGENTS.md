# AGENTS.md — 工程维护约束

本仓库用于构建和发布集成 PostgreSQL 扩展的 Docker 镜像。修改时以当前实现为准，保持构建、扩展加载、初始化和数据持久化行为一致。

## 1. 修改前检查

1. 阅读 README 和本文件。
2. 检查工作区状态，不覆盖已有修改。
3. 涉及工作流时阅读完整 workflow。
4. 涉及扩展时检查 Dockerfile、preload.txt 和 init SQL。
5. 涉及运行配置时检查 Compose 文件与 .env.example。

## 2. 扩展清单与布局

- Dockerfile 中的 pglayers 外部 FROM 是第三方扩展层清单的唯一来源。
- 新增或移除插件时同步维护对应的 COPY stage。
- 区分 pglayers 镜像名、SQL 扩展名和 shared_preload_libraries 动态库名。
- preload.txt 是 shared_preload_libraries 的唯一维护入口；只添加明确要求预加载的库。
- init SQL 只在空数据目录首次初始化时执行；已有数据卷不会自动重放。
- PG17 及以前与 PG18+ 的扩展文件布局不同，修改时必须同时保持两种布局兼容。

## 3. GitHub Actions 约束

- 插件名称从 Dockerfile 动态解析，不在 workflow 中维护第二份插件清单。
- 上游 digest 检查应覆盖官方基础镜像（受 CHECK_BASE_IMAGE 控制）和所有插件层。
- digest 基线只能在对应版本成功构建并推送后更新。
- 日期快照不得覆盖；滚动标签按既定规则更新。
- cleanup 在标签列表读取失败时必须停止破坏性清理。
- 永远不得删除匹配 `^pg[0-9]+$` 的滚动标签。
- GitHub Actions 的 Docker Hub 登录用户名和访问令牌仅使用 Repository secrets；镜像仓库名称及非敏感策略配置使用 Repository variables。
- IMAGE_NAME 必须由 Repository variable 提供，不得在工作流、模板或说明文档中写入具体仓库名；部署端通过本地 .env 提供对应值。
- 工作流开始执行构建计划前必须校验必需的 Repository secrets 和 IMAGE_NAME。
- 保持最小权限，外部输入先校验再用于 shell 操作。

## 4. PostgreSQL 运行与数据安全

- 部署使用已发布镜像，不在部署环境执行镜像构建。
- 同一 PostgreSQL 大版本更新时保持数据卷不变。
- PG18+ 使用 `/var/lib/postgresql`；PG17 及以前使用 `/var/lib/postgresql/data`。
- 不将旧大版本数据目录直接挂载到新大版本。
- 不将 `docker compose down -v` 作为日常更新步骤。
- 删除数据卷、执行级联删除或清理备份前，必须明确说明影响并取得确认。

## 5. 验证要求

按修改范围执行可用检查：

```bash
git diff --check
docker compose --env-file .env config
actionlint .github/workflows/docker-publish.yml
docker buildx build --platform linux/amd64 --build-arg PG_MAJOR=19 .
```

未实际执行的验证不得报告为通过；未完成构建或推送时不得声称镜像已发布。
