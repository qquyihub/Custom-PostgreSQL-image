# CLAUDE.md — Claude Code 项目指南

本仓库用于构建和发布集成 PostgreSQL 扩展的 Docker 镜像。开始任务前先阅读根目录 `AGENTS.md`，本文件只描述 Claude Code 的工作流程。

## 工作流程

1. 阅读 `AGENTS.md` 与 `README.md`。
2. 检查工作区状态和现有差异，不覆盖已有修改。
3. 根据任务读取实现文件：
   - 镜像构建：`Dockerfile`、`.dockerignore`。
   - 扩展配置：`preload.txt`、`init/*.sql`。
   - 自动构建发布：`.github/workflows/docker-publish.yml`。
   - 部署运行：`docker-compose.yml`、`docker-compose.migrate.yml`、`.env.example`。
4. 修改实现时同步更新 README 中相关变量和使用说明。
5. 保持最小改动，不随意重写工作流或改变已有标签规则。
6. 运行与修改范围相匹配的静态检查；未执行的构建、部署或发布验证必须明确说明。

## 维护注意事项

- Dockerfile 是第三方 pglayers 插件层清单的唯一来源。
- `preload.txt` 是启动预加载库清单的唯一维护入口。
- 初始化 SQL 只在空数据目录首次初始化时运行。
- PG17 及以前与 PG18+ 的扩展文件和数据目录布局不同，修改时必须分别核对。
- Docker Hub 登录用户名和访问令牌放在 GitHub Actions Repository secrets；镜像仓库名称及非敏感策略参数放在 Repository variables。
- IMAGE_NAME 必须通过 Repository variable 提供，不在代码、模板或文档中写入具体仓库名；部署端在本地 .env 中填写对应值。
- 任何数据删除、数据卷删除或不可逆数据库操作都必须先取得明确确认。
