# AGENTS.md

本仓库（`myshot`）的开发与交付协作约定：

## 1. 功能开发分工

- 所有具体的功能开发、Bug 修复与代码实现，统一交给 **Codex (`gpt-6.2-sol`, `model_reasoning_effort="high"`)** 执行，例如：
  ```sh
  codex exec -m gpt-6.2-sol -c model_reasoning_effort="high" -C /Users/cherrywj/Developer/myshot ...
  ```
- 主代理负责需求分析、架构评估、向 Codex 下发清晰的技术规范、严格审核 Codex 产出的代码与测试、以及最终构建安装验证。

## 2. Git 提交与 GitHub 同步

- 每次开发与审核完成后，必须走完整的 Git 提交流程并将代码推送到 GitHub 远程仓库（`origin main`）：
  1. 运行 `swift test` 确认全部单元测试通过；
  2. 运行 `./scripts/install-app.sh` 确认签名、本地安装与启动正常；
  3. 检查 `git status` 与 `git diff`，确认无多余临时文件或敏感信息；
  4. 执行 `git add`、`git commit`（提交信息清晰准确）并 `git push origin main` 上传云端。

## 3. 构建、签名与安装约定

- 使用 SwiftPM（`Package.swift`：`MyShotCore` + `myshot` + `MyShotCoreTests`），保持零第三方依赖。
- 通过 `./scripts/build-app.sh` 优先使用本机有效 `Apple Development` 证书签名，避免更新后 macOS 屏幕录制权限失效。
- 本地安装更新统一使用 `./scripts/install-app.sh`，确保系统中只保留唯一一份 `~/Applications/myshot.app` 并完成 LaunchServices 注册更新。
