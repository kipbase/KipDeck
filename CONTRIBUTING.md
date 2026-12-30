# Contributing

感谢愿意为 KipDeck 做贡献！

## 开始之前

- 请先阅读 [README.md](README.md) 和 [AGENTS.md](AGENTS.md)，后者记录了项目的 UI、布局与代码偏好
- 提交代码前请确认能在本地成功执行 `./scripts/build.sh`
- 如果你要改动 `Vendor/StarfoldPackages/` 里的依赖代码，请在 PR 描述中说明改动原因，尽量保持修改最小化
- 本项目以 AGPL-3.0 授权，提交 Pull Request 即表示同意你的贡献按 AGPL-3.0 发布

## 提交 Issue

- 使用仓库的 Issue 模板，尽量写清复现步骤、macOS 版本、Mac 型号和 XBOX 型号
- 不要上传包含 Microsoft / PSN 账号 token、Cookie、Keychain 内容或其他隐私信息的截图和日志

## Pull Request

1. Fork 仓库并从 `main` 创建分支
2. 保持改动聚焦，UI 修改请同时检查明亮 / 暗黑 / 跟随系统模式
3. 运行 `./scripts/build.sh` 验证构建通过
4. 在 PR 中说明改动内容、验证方式和可能的影响

## 发布

维护者使用 `./scripts/release.sh prepare <major|minor|patch>` 升级版本并补充 `CHANGELOG.md`，再执行 `./scripts/release.sh publish` 提交、打 `v*` 标签并推送；随后由 `.github/workflows/release.yml` 自动构建并发布 Release。