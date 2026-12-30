# LanBridgeVPN 跨端数据约定

`network/` 是两个客户端共用的 Go 模块。连接、重连、路由和域名策略在同一处实现。`cmd/lanbridge` 和 `internal/nic` 中的 `_darwin.go`、`_windows.go` 由 Go 按构建目标选择，分别适配 Mac 网络助手和 Windows 服务。

`interop/profile-v3.json` 是隔离的互操作测试样例，不在应用首次启动时加载。`interop/main.swift` 仅用于构建期检查，Mac 和 Windows 的程序都不会编译这个入口。

- 文件：UTF-8 JSON，`format = LanBridgeVPN`，`version = 3`，`profiles` 非空；总计最多 4 MiB、1000 条。每条有字符串 `name, host, port, hub, user, pin, gateway, dns` 和可选字符串 `insideNetworks, insideDomains`。导出只使用这些字段，忽略导入文件中的 ID、保存密码开关和其他未知字段。v1、v2 导入不恢复自定义网段、域名或旧路由规则。
- 连接：单行 UTF-8 JSON（LF 终止）。`server` 是地址和端口，`hub, user, password, cert_sha256, gateway` 是字符串；`dns, intranet_networks, intranet_domains` 是数组。只在本机进程间传递明文连接请求，禁止写入日志或命令行。`STOP` 或连接方关闭管道会取消当前会话。
- macOS：助手校验控制连接身份后创建独立进程组，避免系统回收临时授权进程时连带结束 VPN。助手仍由原控制连接管理。在线时可发送 `CHECK_NETWORK`，仅通知当前助手检查原连接的路由和专属 DNS；不带参数，不修改授权范围，不触发登录。
- 校验：两端调用同一个 `validate` 命令，本机以占位值代替密码。每行一条请求，可批量校验；提交连接时高权限进程再用 `config.Decode` 复核。每行 JSON 最大 32768 字节（不含换行），用户名和 HUB 各 1024 字节，密码 8192 字节；DNS 地址、内网网段、域名各最多 32 项。`interop/validation.json` 中的 `field` 和 `value` 用于覆盖测试配置的单个字段，两端按 `valid` 检查预期。
- 服务响应：`CONNECTED ` 后为包含 `device, address, gateway, dns` 的 JSON。`RECONNECTING` 表示暂时离线，清空旧地址并允许取消；下次 `CONNECTED` 刷新连接信息，不重复保存凭据。`ERROR ` 后为单行 JSON（`code` 和 `message`），客户端也兼容旧版纯文本。`cleanup` 错误需在用户主动停止时也显示。正常处理 `STOP` 并完成网络清理后返回 `STOPPED`。
- `GATEWAY_UNRESPONSIVE` 和 `GATEWAY_RESTORED` 仅在已连接时更新内网响应提示，不清空连接信息、重置计时或重新登录。重连和停止期间忽略这些提示。
- Mac 助手仅在原控制连接上等待同一配置重连，不设空闲时限。每次重新提交并校验完整请求，除密码外其余连接参数必须相同。锁屏、休眠、切换用户或配置后不再复用授权。客户端退出、控制连接关闭或清理失败时助手退出。Windows 只允许单实例本机管道 `LanBridgeVPN.v1`；界面校验 SCM 服务进程 ID，服务核验客户端安装路径、交互会话与用户身份。
- 证书：未知服务器首次连接时，`check-cert` 仅接收服务器地址。系统信任返回 `SYSTEM`；有效期内且自身签名有效的自签名叶证书返回 `PIN <sha256>`。登录时 TLS 再次验证，只有收到 `CONNECTED` 后才保存结果。自签名采用首次使用时信任，无法独立验证首次接触的服务器身份；管理员可在可信配置中预置 `pin`。已有指纹或已在本机通过系统验证的配置不再自动发现，身份不符时停止连接。
