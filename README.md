# Token Monitor Desktop Companion

一个 macOS 桌面用量面板。它显示本日模型用量、估算金额和已连接账户的额度。后台采集进程在 Token Monitor 主窗口退出后继续运行。

## 下载和安装

1. 从仓库的 **Releases** 下载与你的 Mac 对应的包。M 系列芯片选 Apple Silicon，Intel 芯片选 Intel。
2. 解压并运行 `install.command`。也可在终端执行 `./install.command`。
3. 打开 Token Monitor 配置自己需要的订阅或 API 账户。面板会从本机记录里显示当天实际用过的模型，并按 Token 用量排列。

需要 **macOS 14+** 和 **Xcode Command Line Tools**。可用 `xcode-select --install` 安装命令行工具。离线包内附官方签名的 Token Monitor 0.100.1 DMG。安装器会校验 SHA‑256 和开发团队签名，并在本机构建桌面面板。

已有此版本的官方应用可直接使用。若装了其他版本，可以先将官方 0.100.1 应用放在另一个目录，然后运行 `./install.command --token-monitor-app "/path/to/Token Monitor.app"`。安装器会提示正在使用其他同步端或已有采集器的用户，便于保留原来的设置。

## 面板怎么更新

- 实时监听 Token Monitor 已支持的会话来源，按分钟更新桌面画面和额度查询。
- 显示当日 Token 用量最高的四个模型，以及各自的估算金额。完整型号放不下时用短名，悬停可看全名。
- 自动显示最多三项可读取的账户额度。账户状态由原软件的账户设置和已登录来源决定。
- 安装了 AirStats 时，如果屏幕空间足够，面板与 AirStats 同宽并放在它下方。也可以编辑本机的 `~/Library/Application Support/Token Monitor Desktop Companion/placement.json`，设置 `left`、`top`、`width`，并把 `alignWithAirStats` 设为 `false`。
- 账户提供方和采集应用的支持范围随 Token Monitor 版本变化。Token 折算金额用于比较用量，供应商账单提供实际扣费。

本地数据通过带验证的回环接口传递。安装器在每台 Mac 上生成本机密钥。个人模型别名、账户、额度和会话记录来自使用者自己的 Token Monitor，发布包携带通用源码与原厂软件。

## 卸载或构建

```sh
./install.command --uninstall
./install.command --build-only "/tmp/Token Monitor Desktop Companion.app"
```

自动启动在用户登录时注册。卸载会撤销本项目的后台任务，并在仍使用本项目数据源时恢复之前的 Token Monitor 同步设置。本机采集历史会移入应用支持目录里的备份文件夹。

从源码生成两个下载包可运行 `python3 scripts/package.py`。

## 上游与许可

面板布局和后台采集适配基于 [Javis 的 Token Monitor](https://github.com/Javis603/token-monitor)。本项目保留其 MIT 许可，附带的官方应用保留上游签名及第三方许可。
