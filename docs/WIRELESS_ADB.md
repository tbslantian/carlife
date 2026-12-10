# Windows / Mac 通过 Wi-Fi 调试三星手机

工程提供 `Tools/wireless_adb.py`，用于 Android 11 及以上的无线 ADB 配对、连接以及 CarLife 只读诊断。它与 iPad App 的局域网调试服务是两条独立连接：Windows 访问 iPad 查看 App 状态；ADB 连接三星手机读取网络地址、CarLife 监听端口和应用版本。

## 网络与准备

Android 官方的无线调试流程要求电脑与手机处于同一 Wi-Fi 网络。先在三星手机上手动打开开发者选项中的“无线调试”，再授权配对。工具不能从 iPad 开启 Android 调试，也不会安装或启动手机应用、修改系统设置、申请 root 或执行 `adb tcpip 5555`。

当前使用的“手机开热点、iPad 连接热点”可用于验证 iPad App 的局域网调试；电脑也需要接入可访问 iPad 的网络。**三星作为热点提供方时是否能开启并接受无线 ADB，需要在实机确认。**官方同一 Wi-Fi 的说明不等于保证热点提供方可用；如果手机不允许开启无线调试，先将手机、iPad 和 Windows 都连接到同一台路由器完成诊断。路由器的访客隔离或客户端隔离也可能阻止互相连接。

在 Windows 安装 Python 3 和 [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools)。将其目录加入 `PATH`，或通过 `--adb` 指定 `adb.exe`；Mac 使用对应平台的 `adb`。此工具仅依赖 Python 标准库，不会自动下载任何程序。

工具优先使用项目本地 `.tools/platform-tools/adb.exe`（Windows）或 `.tools/platform-tools/adb`（Mac），没有时查找 PATH。本次 Windows 工作区已放入官方便携版 ADB；`.tools` 不提交到 GitHub，也不进入源码 ZIP。克隆到其他电脑后需自行准备相应平台的工具。

## 操作顺序

以下示例在工程根目录执行。IP 和端口只是示例，请逐一替换成手机页面当时显示的值。

1. 手机打开“开发者选项 → 无线调试 → 使用配对码配对设备”，保持配对窗口打开。

   ```powershell
   python Tools/wireless_adb.py pair 192.168.1.73:37183
   ```

   工具会提示输入 6 位配对码，输入时不回显。代码只通过 `adb pair` 的标准输入传递，不写入命令行参数、输出日志或文件。不要把配对码粘贴到聊天或加入脚本。若当前运行环境不能隐藏输入，工具拒绝回显降级，请改用交互式 PowerShell/终端运行。

2. 配对成功后返回“无线调试”主页面，读取“IP 地址和端口”，运行连接命令：

   ```powershell
   python Tools/wireless_adb.py connect 192.168.1.73:40217
   ```

   **这里的连接端口与第 1 步配对端口可能不同。**ADB 使用独立的配对服务和连接服务，不要复用示例端口，也不要默认使用 `5555`。切换网络或重新开启无线调试后，重新核对手机显示的地址和端口。

3. 保持手机处于三星车联的无线连接页面，针对第 2 步的同一个地址采集诊断：

   ```powershell
   python Tools/wireless_adb.py diagnose 192.168.1.73:40217 --output phone-diagnostic.json
   ```

   `diagnose` 不隐式配对或连接。它复用 `Tools/diagnose_phone.py`，以 `--serial` 明确选择设备，避免多台 ADB 设备时误选。省略 `--output` 可直接在终端查看 JSON；指定文件时父目录应已存在，同名文件将被覆盖。

ADB 不在 `PATH` 时，`--adb` 放在子命令前，路径包含空格时加引号：

```powershell
python Tools/wireless_adb.py --adb "C:\Android SDK\platform-tools\adb.exe" pair 192.168.1.73:37183
python Tools/wireless_adb.py --adb "C:\Android SDK\platform-tools\adb.exe" connect 192.168.1.73:40217
python Tools/wireless_adb.py --adb "C:\Android SDK\platform-tools\adb.exe" diagnose 192.168.1.73:40217 --output phone-diagnostic.json
```

Mac 端可以将 `python` 换成 `python3`，将 ADB 路径换成 Mac 的实际路径。

## 如何解读报告

报告读取 IPv4 接口、CarLife TCP 监听以及 `com.samsung.android.carlink`、`com.baidu.carlife.samsung` 的版本字段，不采集完整 logcat 或完整 dumpsys。它不读取配对码。报告会包含局域网地址和应用版本，分享前可自行检查这些内容。

- 在 `ipv4_addresses` 中区分热点 / WLAN 接口与移动数据接口，不能把某个 `10.x.x.x` 地址直接认作热点地址。
- 检查 `7240 / 8240 / 9240 / 9241 / 9242 / 9340` 是否出现，以及 `bind_address`。如只监听 `127.0.0.1`，该监听无法直接从 iPad 访问；通配地址或 Wi-Fi 地址也仍需验证网络可达。
- 权限拒绝或读取失败会标为不可用，不能解读成“没有监听”。Windows 到手机的连接成功，也不能证明 iPad 的网络路径和 CarLife 握手成功。
- ADB 无线连接和 CarLife 传输使用不同端口。ADB 已连接只说明诊断通道可用，不会自动打开 CarLife 服务，也不会解决 CarLife 协议版本或鉴权差异。

原来的 `Connection refused` 发生在 CarLife TCP 建连阶段。报告可以帮助区分地址选择、监听绑定及引擎启动问题，但仅凭拒绝连接日志还不能认定具体原因。完成诊断后，可在手机关闭无线调试；需要取消电脑的持久配对时，在手机“已配对设备”中选择该电脑并忘记。

## 本地验证

```powershell
python Tools/test_wireless_adb.py
python Tools/wireless_adb.py --help
```

测试使用模拟子进程，不连接手机，覆盖端点校验、配对码不进入参数/输出、连接失败识别、超时和明确选择诊断设备等行为。尚需在真实三星手机上验证配对和无线连接。

## 官方依据

- [Android Debug Bridge：Connect to a device over Wi-Fi](https://developer.android.com/tools/adb#connect-to-a-device-over-wi-fi)：Android 11 及以上无线调试、同一无线网络、配对码与 `adb pair` / `adb connect` 流程。
- [AOSP：Architecture of ADB Wifi](https://android.googlesource.com/platform/packages/modules/adb/+/refs/heads/main/docs/dev/adb_wifi.md)：配对服务和 TLS 连接服务的区分。
- [SDK Platform-Tools 下载与版本说明](https://developer.android.com/tools/releases/platform-tools)。
