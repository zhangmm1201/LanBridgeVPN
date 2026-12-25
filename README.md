# 岚桥 VPN · LanBridge

在家或出差时，用岚桥连接公司的 SoftEther VPN，访问内部网站、代码仓库和办公系统。**只有指定的内网流量走 VPN**，微信、视频和普通网页继续使用当前的 Wi-Fi 或有线网络。

[下载最新版本](https://github.com/zhangmm1201/LanBridgeVPN/releases/latest) · [查看更新记录](https://github.com/zhangmm1201/LanBridgeVPN/releases)

![岚桥 VPN 的 Mac 界面：左侧为深色模式下的配置列表，右侧为浅色模式下的连接详情。图中为示例配置。](assets/QuickStart.png)

## 第一次连接

岚桥使用 **SoftEther 原生协议**，需要已有的 VPN 账号。有配置文件就直接导入，只有账号信息则按下方说明手动添加。

### 已经收到 `.json` 配置文件

1. 在首页点 **导入配置** 或 **导入**，选择文件。
2. 核对服务器和用户名，确认导入。如果文件里是别人的用户名，先点 **编辑** 改成自己的账号。
3. 在「我的配置」中选中刚导入的配置，点 **连接**，按提示输入自己的 VPN 密码。

### 用模板创建配置文件

1. 复制安装包旁的 `dist/example.json`，另存为 `office.json`，用文本编辑器打开。使用源码时，可以从 [config/example.json](config/example.json) 复制模板。
2. 把 `host`（服务器）、`port`（端口）、`hub`（虚拟 HUB）和 `user`（用户名）换成自己的信息。`name` 是列表中显示的名称。端口也要保留双引号，例如 `"992"`。
3. 需要访问其他内网网段或使用内网域名时，按管理员提供的信息填写 `insideNetworks`（如 `"10.20.0.0/16"`）和 `insideDomains`（如 `"corp.example"`）。多项用英文逗号分隔。未指定的项目保留 `""`。
4. 保存后在首页导入 `office.json`。**密码在连接时输入，不写进文件。** `version: 3` 是配置文件格式版本，请保留原值。

### 手动添加配置

点 **新增配置**。名称可以留空，也可以取一个容易区分的名字，例如「办公室」。其余五项请按管理员提供的信息填写：

| 填写项 | 填什么 |
| --- | --- |
| 服务器 | VPN 服务器的主机名或 IP 地址，不是要访问的内网网址 |
| 端口 | 管理员提供的数字，例如 `992`。这只是示例，不是默认值 |
| 虚拟 HUB | 服务器上的虚拟网络名称，例如 `Office`。不确定时请向管理员确认 |
| 用户名 | 你的 VPN 登录账号 |
| 密码 | 该账号的 VPN 密码 |

如果管理员还提供了内网网段或域名，在 **高级设置** 中填入。点 **保存配置**，回到首页选中这条配置，再点 **连接**。

### 连接时出现提示怎么办？

- **系统请求授权**：岚桥需要权限来设置网络。按系统提示使用电脑的管理员凭据，VPN 密码只填在岚桥的登录框里。
- **服务器身份已变更**：岚桥会在首次连接成功后记住服务器身份。后续验证失败时会停止连接，请联系管理员获取最新配置。

窗口显示 **已连接** 后，就可以打开浏览器访问内网站点，或用平时的工具拉取代码了。

## 常见问题

### 已经连上，为什么打不开内网？

先确认选中了正确的配置。断开后，点 **编辑 → 高级设置**，根据现象核对下面两项：

| 遇到的情况 | 检查哪里 | 示例 |
| --- | --- | --- |
| 直接访问内网 IP 也不通 | **内网网段**：哪些地址需要走 VPN | `10.0.0.0/8` 表示所有以 `10.` 开头的 IPv4 地址 |
| 用 IP 能访问，但用域名打不开网站 | **内网域名**：哪些域名需要向内网 DNS 查询 | 填 `corp.example` 即可覆盖 `git.corp.example`，不用写 `https://` 或 `*.` |

示例仅说明格式，请使用管理员提供的值。多项用逗号分隔。网段留空时，默认只连接 VPN 分配的子网。网关和 DNS 服务器通常可以留空。保存后重新连接，让修改生效。

### 以前用系统 VPN 要填共享密钥，岚桥在哪里填？

岚桥使用 SoftEther 原生协议，用用户名和密码登录，无需填写 L2TP/IPsec 的共享密钥。如果你手里只有共享密钥和账号，请先向管理员确认服务器是否支持 SoftEther 原生连接，并索取端口和虚拟 HUB 名称。

### 能让所有上网流量都经过 VPN 吗？

目前只支持内网分流。访问公网时仍使用本地网络，因此连接后公网 IP 通常不会改变。

## 从源码打包

准备 Python 3.9 或更高版本。以下命令在包含 `build.py` 的项目根目录执行，生成的文件都在 `dist/`。每个架构对应一个独立安装包。

### macOS · DMG

在 Mac 上安装 Xcode 或命令行工具（`xcode-select --install`）。缺少合适的 Go 编译器时，脚本会自动下载并校验。双击 `build_tools/build.command` 可打包两个架构，或按需运行其中一条命令：

```sh
# Apple 芯片
python3 -B build.py --platform macos --arch arm64

# Intel 处理器
python3 -B build.py --platform macos --arch x86_64
```

### Windows · EXE

准备 Go 1.26.5 或更高版本、.NET 10 SDK 和 NSIS 3（Unicode）。在 Windows 上双击 `build_tools/build.bat` 可打包两个架构，或在 PowerShell 中按需运行其中一条命令：

```powershell
# x64
python -B build.py --platform windows --arch x64

# ARM64
python -B build.py --platform windows --arch arm64
```

在 Mac 上交叉打包 Windows 版时，将命令开头的 `python` 换成 `python3`。两个平台都可以用 `--arch all` 一次生成该平台的两个安装包。

推送到 `main` 前，在 [config/release-notes.md](config/release-notes.md) 写好本次更新内容。四个安装包构建完成并通过检查后，GitHub Actions 会自动发布新版本。发布页与客户端弹窗共用这份说明。详见[构建与发布指南](build_tools/README.md)。

## 许可证

岚桥自有代码采用 [MIT 许可证](LICENSE)。基于 secon 的[共享网络模块](src/shared/network/LICENSE)保留 Apache-2.0 许可及[原始声明](src/shared/network/NOTICE)，其他组件见[第三方许可](THIRD_PARTY_LICENSES.txt)。
