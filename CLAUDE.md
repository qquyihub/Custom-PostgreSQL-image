# CLAUDE.md — Claude Code 项目指南

本仓库用于通过 pglayers 构建 PostgreSQL 自定义镜像，并由 GitHub Actions 发布到 Docker Hub。开始任务前先阅读根目录 `AGENTS.md`。

## 工作流程

1. 阅读 `AGENTS.md` 与 `README.md`。
2. 检查工作区状态和现有差异，不覆盖已有修改。
3. 根据任务读取实现文件：
   - 镜像构建：`Dockerfile`、`.dockerignore`。
   - 扩展配置：`Dockerfile` 中的 pglayers 层及对应复制逻辑。
   - 自动构建发布：`.github/workflows/docker-publish.yml`。
4. 修改实现时同步更新 README 中相关构建参数和使用说明。
5. 保持最小改动，不随意重写工作流或改变已有标签规则。
6. 运行与修改范围相匹配的静态检查；未执行的构建或发布验证必须明确说明。

## 维护注意事项

- Dockerfile 是第三方 pglayers 插件层清单的唯一来源。
- 本仓库只安装 pglayers 扩展文件，不自动预加载扩展，也不自动执行 `CREATE EXTENSION`；应用按需启用。
- PG17 及以前与 PG18+ 的扩展文件布局不同，修改时必须分别核对。
- 默认构建 `linux/amd64,linux/arm64`；Repository variable `BUILD_PLATFORMS` 可切换为受支持的单平台或双平台组合。
- 多平台测试容器显式指定目标平台；PostgreSQL 初始化就绪检查使用 `127.0.0.1` TCP 和 SQL 探测，避免把仅监听 Unix socket 的临时初始化服务误判为正式服务。
- Docker Hub 登录用户名和访问令牌放在 GitHub Actions Repository secrets；镜像仓库名称及非敏感构建策略放在 Repository variables。
- IMAGE_NAME 必须通过 Repository variable 提供，不在代码或文档中写入具体仓库名。
- 本仓库不维护数据库实例部署、容器编排、运行时环境变量或数据迁移配置。
- 未实际完成的构建、测试或推送不得描述为成功。
