# 岚桥 VPN · 构建与发布

[返回使用指南](../README.md)

以下命令均在项目根目录执行。`build.py` 是两个平台的统一入口，省略 `--platform` 时默认选择本机平台。中间文件在 `.build/`，独立安装包在 `dist/`，两个目录均由 Git 忽略。完整项目含 `src/windows/` 和 `src/shared/`；从 Mac 应用提取的随包源码只含构建 Mac 版所需的部分。

## 自动发布

1. 编辑 [config/release-notes.md](../config/release-notes.md)，替换为本次面向用户的更新说明。每项一行，使用 `- ` 开头，共 1–600 字。客户端按纯文本显示；无需在正文重复版本号。未改动此文件时会复用原文。
2. 推送到 `main`。[Release 工作流](../.github/workflows/release.yml) 在 Intel Mac 上运行完整的 Intel 测试，交叉编译 Apple 芯片版，并检查两种 DMG 的挂载、签名和架构。Apple 芯片版的运行测试请在本机执行 `python3 -B build.py --platform macos --arch arm64 --test`。Windows 任务在 x64 主机上测试核心逻辑并分别打包 x64、ARM64。任一任务失败则不发布。其他分支和标签不会触发发布。
3. 在 [Actions](https://github.com/zhangmm1201/LanBridgeVPN/actions/workflows/release.yml) 查看进度。工作流向 [Releases](https://github.com/zhangmm1201/LanBridgeVPN/releases) 上传四个安装包、公开配置模板和自动生成的 `update.json`。每个附件旁可查看 SHA-256 校验值。源码由 GitHub 根据版本标签自动提供（ZIP 和 tar.gz）。发布任务使用 GitHub 自动提供的 `GITHUB_TOKEN`，只有该任务申请 `contents: write`。

`config/release.json` 中的 `version` 和 `buildNumber` 对应 Release 工作流的基准运行序号 `baseRun`（默认为 1）。CI 将运行序号与 `baseRun` 的差值分别加到补丁号和构建号上。第 11 次是 `0.10.0`（30），第 12 次是 `0.10.1`（31）。失败会占用序号，重跑同一次任务不会再加一。升级主版本或次要版本时，将 `baseRun` 设为下一次运行序号，同时填写目标版本和构建号。`minimumMacOS` 仅在兼容范围改变时调整。

GitHub 提供的 `Source code` 保留标签提交中的起始版本。要在本机重建同一版本，解压后先在 `config/release.json` 中填入发布版本和对应构建号，再执行打包命令。例如，重建 `v0.9.5` 时填写 `"version": "0.9.5"` 和 `"buildNumber": 22`。

客户端只从 `releases/latest/download/update.json` 直接下载版本信息，在本地比较正式版的三段数字版本号。附件不可用或无效时结束本次检查。更新说明来自发布正文，只有匹配当前架构的附件带有文件大小和 SHA-256 摘要时才提示下载。

下载在普通用户进程中完成，校验通过后才能选择「立即更新」。Mac 验证镜像中的应用版本、标识和签名，等待旧进程退出后在同一卷交换应用；Windows 安装器等待客户端释放互斥量。检查不发送账号、VPN 配置或密码；不会静默安装。自动检查失败时不弹窗，可手动重试。

`config/example.json` 是公开模板，打包时只在 `dist/example.json` 不存在时复制一份。请把个人配置保存在源码目录之外。

## 公开源码

在完整源码目录运行 `python3 -B build.py --source-only`，生成 `dist/LanBridgeVPN-<版本号>-Source.zip`。此命令只需要 Python，不会构建或安装客户端。发布前请解压复核源码、示例数据、截图和许可证。不要上传整个 `dist/`，其中的 `example.json` 可能是个人副本。

`build_tools/source.py` 统一控制源码包与安装包内的 `Source.zip`。新增资源或构建文件时，请检查清单。公开模板与审核过的内容不一致时会停止打包；有意更新模板时，请先确认只含示例信息，再更新 `EXAMPLE_SHA256`（按 LF 换行计算）。更新 Go 依赖时，请同步更新 `THIRD_PARTY_LICENSES.txt` 内的版本和许可原文。

## macOS 打包

1. 在 Mac 上准备 Xcode 或安装带有 Swift 编译器和 macOS SDK 的 Command Line Tools：`xcode-select --install`。本项目使用 Python 3.9 及以上版本，构建本身只用 Python 标准库。
2. 双击 `build_tools/build.command`，或在此目录打开终端，运行 `python3 build.py --arch all`，分别构建两个包。只需要一个架构时，按下表选择。
3. 在终端运行 `open dist` 查看已生成的 DMG。重复构建会更新同名 DMG，不会替换已安装的应用。两种架构默认都检查镜像。

| 目标 | 命令 |
| --- | --- |
| Apple 芯片 | `python3 build.py --arch arm64` |
| Intel 处理器 | `python3 build.py --arch x86_64` |

Go 第三方包已放在 `src/shared/network/vendor`，不需要下载模块。构建脚本优先使用已有的 Go 1.26.5 或更高版本；也可设置 `LANBRIDGE_GO` 为 go 可执行文件的绝对路径。没有合适的编译器时，脚本按本机架构下载 `config/toolchain.json` 指定的 Go 版本，校验 SHA-256 后解压到 `.build/`，不修改系统安装。已有合适的 Go 和 Apple 工具链时可离线构建。构建缓存可删除。

### macOS 验证

用 `--arch all --test` 一次测试两种架构，或按下面的命令分别测试。

镜像检查会校验 DMG、只读挂载，检查独立安装程序的签名、安装窗口资源和旧版内置更新使用的隐藏链接。脚本通过该链接将客户端复制到临时目录，卸载镜像后检查签名、内附源码、执行权限以及主程序和网络助手的架构。

可加 `--test` 运行网络、配置、钥匙串、更新弹窗和菜单测试。Apple 芯片的 Mac 如已安装 Rosetta，可运行 Intel 测试。要求测试但无法执行目标架构时，脚本将报告失败。登录使用模拟服务和独立的临时钥匙串条目；不接入实际 VPN。菜单测试会短暂显示测试窗口。应用使用本机临时签名，未使用 Developer ID 或 Apple 公证。

```sh
python3 build.py --arch arm64 --test
python3 build.py --arch x86_64 --test
```

## Windows 打包

当前 Windows 测试包由 Mac 交叉编译，尚未完成 Windows 实机验收。安装包与自研程序未做 Authenticode 签名，Wintun 使用官方签名版本。x64 和 ARM64 是两个独立安装包，ARM64 包中的客户端、服务、.NET 原生运行时和 Wintun 均为 ARM64；NSIS 安装器外壳本身是 x86，会由 Windows 兼容层启动。

在 Windows 11 上双击 `build_tools/build.bat` 会分别生成两个安装包，完成后打开 `dist/`。也可以在 Mac 上交叉编译。构建依赖：Python 3.9+、Go 1.26.5 或更高版本、.NET 10 SDK 和 NSIS 3（Unicode）。在源码根目录运行：

```powershell
python -B build.py --platform windows --arch x64 --test
python -B build.py --platform windows --arch arm64
```

省略 `--arch` 时只生成 x64 包。`--arch all` 在 `dist/` 分别生成 `Windows-x64-Setup.exe` 和 `Windows-ARM64-Setup.exe` 结尾的安装包。`--test` 在打包前运行一次宿主机测试；`--test-only` 只运行测试。打包时检查客户端、服务、驱动和 .NET 原生组件的架构，不安装或启动服务。

Mac 上用 `python3 -B build.py --platform windows --arch arm64` 单独打 ARM64 包。脚本复用 Mac 的 Go 工具链；若 `PATH` 中没有 `dotnet` 或 `makensis`，会查找 `.build/dotnet-sdk/` 和 `.build/makensis/<版本>/`。测试模式额外用 Swift 和 Mac 助手做双向配置校验。

首次构建需允许 NuGet 下载对应的 Windows 运行时，并从 Wintun 官网获取 0.14.1，校验 SHA-256 后封装匹配架构的 DLL 和许可证。也可预置 `.build/windows/wintun-0.14.1.zip`。两个架构的 .NET 中间文件分别放在 `.build/windows/x64/` 与 `.build/windows/arm64/`。Go 模块从 `src/shared/network/vendor` 离线构建。版本号和构建号共用 `config/release.json`。

### Windows 实机验收

1. 在 Windows 11 x64 和 ARM64 上分别测试默认目录和自定义目录（包含中文、空格）。保留启动勾选，点击「完成」后确认主窗口自动打开。先不连接，在源码根目录以当前桌面用户的 64 位 PowerShell 运行下面的检查，路径换成实际安装位置。脚本会检查安装包架构、两个快捷方式、主窗口、服务及卸载入口。交互检查时由你在客户端连接和断开；可把示例 URL 替换为两个获授权的实际内网站点，也可省略两个 URL 参数。脚本不读取密码或修改网络。

```powershell
.\src\windows\tests\Check-Installation.ps1 -ExpectedArchitecture arm64 -ExpectedInstallLocation 'D:\办公 软件\LanBridgeVPN' -ExpectLaunched
.\src\windows\tests\Check-Installation.ps1 -Interactive -InternalUrl 'https://git.corp.example/' -SecondUrl 'https://portal.corp.example/'
```

2. 验证新增、复制不允许空密码，编辑可保留原密码，切换账号或服务器后不能复用原密码。测试 Mac 双向导入、托盘、系统深浅模式、自签名首次连接无弹窗、错误密码不保存新身份、指纹不匹配时拒绝连接。
3. 连接后验证两个站点和实际 Git 拉取，同时确认公网网页和微信收发正常。断开后检查临时网卡和专属 NRPT 规则消失，原默认路由及本机 DNS 未变化。再检查已有策略冲突、网络切换、睡眠唤醒、退出、服务重启、升级及卸载。
4. 从旧测试包覆盖安装（包括版本号高于新包的情况），检查默认位置、改选目录、原配置、重新运行安装包及取消勾选启动。确认重装后只有一套服务和入口，两个快捷方式都能启动新版本，卸载后两个快捷方式和服务都已删除。
5. 发行前用组织的代码签名证书签署客户端、网络服务及最终安装程序，并在干净的 Windows 11 系统上复测。

## 连接和配置的职责

用户可以保存多个配置，同一时间只运行一条隧道。Mac 和 Windows 各自保管配置、密码和交互状态；Go 助手不保存账号。修改网络策略时集中改 `src/shared/network/internal/`，并在两端运行同一批导入样例。

| 变更 | 修改位置 | 验证方法 |
| --- | --- | --- |
| 请求字段和校验 | `config/config.go`，`src/shared/README.md` | `config` 测试、`src/shared/interop/validation.json` 和双向导入测试 |
| 初次连接、重连、取消 | `engine/engine.go` 和 `engine/session.go` | `engine` 模拟时钟测试；Mac 的 `Profiles` 与 Windows 的 `ConnectionTests` |
| 隧道内网关检测 | `engine/gateway.go` 和 `l2/gateway.go` | `engine` 区分网关无响应与会话断开，`l2` 验证探测、ARP 刷新和回包过滤 |
| 虚拟网卡 MAC | `engine/mac.go`、`engine/mac_darwin.go` 和 `engine/mac_windows.go` | `engine/mac_test.go` 验证同名设备的 DHCP 标识、地址复用及并发初始化 |
| DHCP 和网关 | `engine/nic.go` | `engine/network_test.go` |
| 允许哪些网段、DNS 走隧道 | `nic/split_plan.go` | `nic` 路由边界、冲突、回滚测试 |
| 实际配置系统网卡和 DNS | `nic/netcfg_darwin.go`、`nic/netcfg_windows.go` 和 `nic/dns_windows.go` | Mac 模拟命令回滚、双端实机连接及断开 |

初次连接不循环重试。会话掉线后先结束旧会话并撤销网络设置，再以 1、2、4、8 秒（上限）间隔重试。连续短断线共用从首次掉线开始的 75 秒恢复窗口，连接稳定运行 75 秒后再掉线才开启新窗口。窗口到期不会中断已建立的连接。用户主动停止、服务器拒绝、证书不符、配置错误或清理失败时停止重试。只有新网络设置完成，才会重新报告已连接。

客户端每 5 秒通过隧道向内网网关发送一次 ICMP 回显请求。连续两次收到对应回包后，若一轮既没有回显应答，也没有网关或跨网段返回的 TCP/UDP 单播数据，下一轮会刷新网关 ARP，持续无响应时每 30 秒再刷新一次。连续 4 轮无响应只提示「内网网关无响应」，保留隧道、路由、DNS 和连接计时；收到有效回包或上述业务数据后解除提示。无网关或网关一直禁用 ping 时不启用这项判定。VPN 服务器心跳、ARP 和广播不算内网恢复。会话读超时仍按服务器协商的超时时间独立处理。

数据帧、DHCP 和心跳每次写入前单独设置协商的写超时。收到心跳不会推迟写超时；空闲不会触发写超时。macOS 收到网络配置变化或唤醒事件时合并 1 秒内的通知，只补回缺失的原有路由和专属 DNS 键。检查或修复失败后间隔 3 秒再试一次，不直接触发重连。断开前先停止检查，清理时跳过已由其他接口接管的路由。

网络助手首次连接时随机生成一个本地管理的单播 MAC。Mac 保存在 `/private/var/db/LanBridgeVPN/adapter.mac`，Windows 保存在 LocalSystem 服务账户的 `%LOCALAPPDATA%\LanBridgeVPN\adapter.mac`。该文件只含 6 个地址字节，不随配置导出，也不要复制到其他设备的系统镜像。重连、重启和应用更新沿用同一地址。从按电脑名生成地址的旧版升级时，首次连接会换用新 MAC，DHCP 可能分配不同的内网 IP；若有静态绑定，需同步更新。

## 源码目录

| 目录 | 职责 |
| --- | --- |
| `src/macos/app/` | Swift 入口、窗口、菜单栏、配置、钥匙串和连接状态 |
| `src/windows/app/` | WPF 界面、托盘、凭据管理和服务通信 |
| `src/windows/core/` | 配置校验、导入导出和连接流程 |
| `src/shared/network/` | 独立 Go 模块，包含 `go.mod`、离线依赖 `vendor/`、助手入口 `cmd/lanbridge/` 和网络实现 `internal/` |
| `src/shared/interop/` | Swift 与 C# 共用的导入样例、校验数据和互操作测试入口 |
| `src/macos/tests/`、`src/windows/tests/` | 各自的客户端测试、模拟助手和 Windows 安装检查脚本 |
| `assets/` | 客户端图标、日夜插图、快速入门截图和 DMG 布局资源 |
| `config/` | 版本信息、Go 工具链下载清单和公开配置模板 |
| `build_tools/` | `project.py` 集中定义路径与版本，`macos.py`、`windows.py` 负责各平台打包，`bundle.py` 负责源码归档与模板分发 |

跨端数据格式见[共享模块说明](../src/shared/README.md)。Go 模块的原始许可和声明在 `src/shared/network/LICENSE` 与 `src/shared/network/NOTICE`，第三方许可合集见 [THIRD_PARTY_LICENSES.txt](../THIRD_PARTY_LICENSES.txt)。

Windows 的用户配置在 `%LOCALAPPDATA%\LanBridgeVPN\profiles.json`，服务名为 `LanBridgeVPN`，程序位于安装目录的 `app` 子目录。安装器和服务共用 64 位系统卸载项中的 `InstallLocation`。双方校验身份，控制管道关闭后撤销连接。
