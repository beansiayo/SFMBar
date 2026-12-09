# Contributing to SFMBar

感谢你对 **SFMBar** 的关注！欢迎提交 Issue 或 Pull Request。

## 设计原则

在提交新功能前，请尽量遵循 SFMBar 的核心设计理念：

- **原生与轻量**：纯 Swift / AppKit 实现，不引入 Electron、WebView 或重型第三方依赖。
- **克制与清晰**：菜单栏保持窄小简洁、固定宽度无抖动；设置文案直白、避免冗余装饰。
- **低功耗优先**：避免无意义的后台子进程创建与高频重绘，休眠/息屏时自动停掉轮询。

## 本地开发

```bash
# 编译到 build/SFMBar.app（不重启正在运行的版本）
make build

# 编译安装到 ~/Applications/SFMBar.app 并启动
make install

# 重新生成 AppIcon.icns
make icon

# 打包发布用 zip
make dist
```

## 提交规范

- 编译需保持 **零警告、零错误**（CI 会在 `macos-latest` 自动执行 `make build` 验证）。
- 提交前请勿将任何个人订阅链接、节点配置或证书文件纳入 Git。
