# Token Monitor Desktop Companion

一个 macOS 桌面用量面板。它显示本日模型用量、估算金额和已连接账户的额度。后台采集进程在 Token Monitor 主窗口退出后继续运行。

## 下载和安装

1. 在 [Releases](https://github.com/WayneSsss666/token-monitor-desktop/releases/latest) 下载对应的 DMG。M 系列芯片选 Apple Silicon，Intel 芯片选 Intel。
2. 双击 DMG，打开「安装桌面用量面板」，点击「安装」。
3. 打开 Token Monitor 配置自己需要的订阅或 API 账户。面板会按 Token 用量显示当天实际使用的模型。

需要 **macOS 14+**。安装器和面板在发布前已编译，收件人的 Mac 无需安装 Xcode 或命令行工具。镜像内附官方签名的 Token Monitor 0.100.1。

**签名状态**：当前公开版本的自制安装器及桌面面板使用临时签名，尚未完成 Apple 公证。macOS 可能要求额外确认或阻止打开，具体以系统提示为准。随包的官方 Token Monitor 保留上游签名。

已有官方 0.100.1 可直接复用。图形安装器支持升级本项目先前版本，沿用原位置、本机数据和后台任务。若已经使用不同版本的 Token Monitor，请先确认软件兼容性。

## 面板怎么更新

- 实时监听 Token Monitor 已支持的会话来源，按分钟更新桌面画面和额度查询。
- 显示当日 Token 用量最高的四个模型，以及各自的估算金额。完整型号放不下时用短名，悬停可看全名。
- 自动显示最多三项可读取的账户额度。账户状态由原软件的账户设置和已登录来源决定。
- 安装了 AirStats 时，如果屏幕空间足够，面板与 AirStats 同宽并放在它下方。也可以编辑本机的 `~/Library/Application Support/Token Monitor Desktop Companion/placement.json`，设置 `left`、`top`、`width`，并把 `alignWithAirStats` 设为 `false`。
- 账户提供方和采集应用的支持范围随 Token Monitor 版本变化。Token 折算金额用于比较用量，供应商账单提供实际扣费。

本地数据通过带验证的回环接口传递。安装器在每台 Mac 上生成本机密钥。个人模型别名、账户、额度和会话记录来自使用者自己的 Token Monitor，发布包携带通用源码与原厂软件。

## 卸载与开发

源码目录保留卸载入口：

```sh
./install.command --uninstall
```

卸载会撤销本项目的后台任务，并在仍使用本项目数据源时恢复之前的 Token Monitor 同步设置。本机采集历史会移入应用支持目录里的备份文件夹。

发布端可运行 `python3 scripts/build_dmg.py` 生成两种架构的 DMG。已配置 Developer ID Application 和公证钥匙串档案时，可加 `--signing-identity` 和 `--notary-profile`。源码构建才需要 Python、Swift 编译器和 Xcode 命令行工具。

## 上游与许可

面板布局和后台采集适配基于 [Javis 的 Token Monitor](https://github.com/Javis603/token-monitor)。本项目保留其 MIT 许可，附带的官方应用保留上游签名及第三方许可。
