# AGENTS.md — 工程维护约束

本仓库只用于使用 pglayers 构建 PostgreSQL 自定义镜像，并通过 GitHub Actions 发布到 Docker Hub。不要将数据库实例部署、容器编排、运行时环境变量或数据迁移流程纳入本仓库的构建职责。

## 1. 修改前检查

1. 阅读 README 和本文件。
2. 检查工作区状态，不覆盖已有修改。
3. 涉及工作流时阅读完整 workflow。
4. 涉及扩展时检查 Dockerfile、preload.txt 和 init SQL。
5. 以 Dockerfile 为扩展层清单的唯一来源。

## 2. 扩展清单与布局

- Dockerfile 中的 pglayers 外部 FROM 是第三方扩展层清单的唯一来源。
- 新增或移除插件时同步维护对应的 COPY stage。
- 区分 pglayers 镜像名、SQL 扩展名和 shared_preload_libraries 动态库名。
- preload.txt 是 shared_preload_libraries 的唯一维护入口；只添加明确要求预加载的库。
- init SQL 由 PostgreSQL 官方入口脚本在空数据目录首次初始化时执行；已有数据不会因更新镜像而自动重放。
- PG17 及以前与 PG18+ 的扩展文件布局不同，修改时必须同时保持两种布局兼容。

## 3. GitHub Actions 约束

- 插件名称从 Dockerfile 动态解析，不在 workflow 中维护第二份插件清单。
- 上游 digest 检查应覆盖官方基础镜像（受 CHECK_BASE_IMAGE 控制）和所有插件层。
- digest 基线只能在对应版本成功构建并推送后更新。
- 日期快照不得覆盖；滚动标签按既定规则更新。
- cleanup 在标签列表读取失败时必须停止破坏性清理。
- 永远不得删除匹配 `^pg[0-9]+$` 的滚动标签。
- Docker Hub 登录用户名和访问令牌仅使用 GitHub Actions Repository secrets；镜像仓库名称及非敏感构建策略使用 Repository variables。
- IMAGE_NAME 必须由 Repository variable 提供，不得在工作流或文档中写入具体仓库名。
- 工作流开始执行构建计划前必须校验必需的 Repository secrets 和 IMAGE_NAME。
- 保持最小权限，外部输入先校验再用于 shell 操作。

## 4. 验证要求

按修改范围执行可用检查：

```bash
git diff --check
actionlint .github/workflows/docker-publish.yml
docker buildx build --platform linux/amd64 --build-arg PG_MAJOR=19 .
```

未实际执行的验证不得报告为通过；未完成构建或推送时不得声称镜像已发布。
