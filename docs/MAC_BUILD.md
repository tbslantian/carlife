# 在 Mac 上编译 CarLifePad

CarLifePad 是面向 iPadOS 16 及以上的原生接收端原型。Windows 可以编辑源代码、生成 Xcode 工程和做结构检查；Apple 框架的实际编译、签名与真机运行必须在安装 Xcode 的 macOS 上完成。建议使用 Xcode 15 或更新版本，工程使用 Swift 5 语言模式。

## 1. 将完整项目复制到 Mac

复制整个项目目录，至少保留以下内容及其相对位置：

```text
CarLifePad.xcodeproj/
App/
Packages/CarLifeCore/
Tools/
docs/
LICENSE
LICENSES/
Tests/
```

`.xcodeproj` 会引用外面的 Swift 文件和本地 Swift Package，因此不能只复制 `.xcodeproj`。`.research/` 是本地参考资料目录，无须复制。Xcode 首次解析依赖需要联网下载 SwiftProtobuf；无需安装 CocoaPods 或 XcodeGen。

在项目根目录运行：

```sh
python3 Tools/generate_project.py
python3 Tools/verify_project.py
open CarLifePad.xcodeproj
```

已附带生成好的工程。增加、删除或重命名 `App/` 下的 Swift 文件后，再运行生成器刷新源文件列表。生成器会保留现有工程内的开发团队和 Bundle ID，也可以显式指定：

```sh
python3 Tools/generate_project.py \
  --bundle-id com.yourname.CarLifePad \
  --team YOURTEAMID
```

`YOURTEAMID` 要替换成 Apple 分配的 10 位 Team ID。也可设置 `CARLIFEPAD_BUNDLE_ID` 和 `CARLIFEPAD_TEAM` 环境变量。不要直接使用示例 Team ID。

## 2. 先检查依赖和模拟器编译

选择 `CarLifePad` scheme，等待 Xcode 完成 Swift Package 解析。随后可从终端运行：

```sh
xcodebuild -project CarLifePad.xcodeproj -scheme CarLifePad \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO build
```

协议包的测试单独运行：

```sh
swift test --package-path Packages/CarLifeCore
```

也可以一次执行工程检查、协议测试、H.264 解析测试和模拟器编译：

```sh
bash Tools/check_on_mac.sh
```

协议固定为 **CarLife 1.0**，iPad 应用采用已在三星 CarLife 8.6.6 上观察的结果确认与功能协商顺序。挑战响应与内容加密尚未实现，详见 [三星实测握手](SAMSUNG_HANDSHAKE.md)。

模拟器编译能验证 Apple SDK 接口和工程配置；它不能证明三星车联能够连接，也不能代表真机无线发现、硬件解码和触控延迟。Windows 上的 `verify_project.py` 仅检查工程语法、文件引用、Info.plist 和 scheme，不执行 Swift 类型检查。

如果 Mac 安装了多个 Xcode，先用 `xcode-select -p` 确认当前选中的开发者目录，或为当前命令指定 `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`。

## 3. 签名并安装到 iPad

1. 在 Xcode 打开项目，选择 `CarLifePad` target → `Signing & Capabilities`。
2. 勾选 `Automatically manage signing`，选择自己的 Team，并将 Bundle Identifier 改为自己可用的唯一标识。
3. 用数据线连接 iPad，在 iPad 上信任这台 Mac；若系统要求，在「设置 → 隐私与安全性 → 开发者模式」启用开发者模式，并按提示重启。
4. 在运行目标中选择真实 iPad，点击 Run。首次使用网络时允许「本地网络」访问。

项目不包含证书、私钥或描述文件。可用的安装方式、签名有效期、设备数量和 IPA 导出选项取决于你自己的 Apple 账号与描述文件。若需要 IPA，选择实际设备或通用 iOS 设备作为目标，再执行 `Product → Archive`，在 Organizer 选择适用于自己账号的分发/导出方式。

## 4. 首次连接按手动 IP 路线验证

本工程依据已检查的 CarWithin 协议实现：**iPad 是 TCP 客户端，主动连接手机提供的 CarLife 多通道服务**。不能仅凭“接收端”这个名称推导 iPad 必须监听 TCP 端口。

1. 在三星 S26 Ultra 上开启热点，让 iPad 接入；也可让两台设备加入允许设备互通的同一局域网。
2. 在手机上打开三星车联/CarLife，进入能够实际启动 CarLife 连接服务的界面。
3. 在 iPad 应用中填写手机在该网络上的 IP，按应用界面的连接操作验证。
4. 若连接失败，先保留应用诊断日志，确认手机是否真正开始监听服务、网络是否隔离客户端、协议版本和设备握手是否匹配。

**连上热点或输入 IP 本身不会启动三星车联服务。** 目前未用你的 S26 Ultra 与 iPad 做实机验证，因此不能保证该版本的三星车联允许本工程进入无线会话。连接、鉴权或视频协商失败时，应依据实际握手日志定位；不能用示例设备参数宣称已经通过厂商兼容性验证。

初始版本建议在应用前台、横屏条件下使用。应用运行会话时可保持屏幕常亮；退出会话或离开前台时应释放相应资源。iPadOS 可能挂起后台应用，本工程不承诺无限后台保活。

## 5. 局域网发现与权限

`App/Info.plist` 已提供 `NSLocalNetworkUsageDescription`。初始默认配置不声明猜测的 Bonjour 服务，也不启用受限的 multicast entitlement。手动 IP 单播连接是首个验证路径。

若后续启用 UDP 广播或多播发现，iPad 真机上的发送/接收可能需要 Apple 的 `com.apple.developer.networking.multicast` 权限、对应能力批准以及匹配的描述文件。仅向 `.entitlements` 写入这个键并不会取得权限。应在确认所需发现协议并具备签名条件后配置，继续保留手动 IP 作为可诊断的入口。

## 6. 音频与测试边界

当前以视频接收和触控回传为主。即使 iPad 收到媒体/TTS 数据后丢弃且不申请音频焦点，也不会强制手机把音频送到车载蓝牙。需要在手机端实际检查车载蓝牙的媒体音与导航音路由，分别验证。

建议按顺序记录测试结果：多通道 TCP 建立 → 协议/设备信息握手 → 视频初始化 → 第一帧 → 点击/滑动回传 → 断开再连接。只有这些步骤在真实设备上通过，才能确认你的设备组合可用。项目中的协议测试和工程结构检查不能替代这一步。

## 7. 用模拟手机验证应用

在 Mac 上运行 `python3 Tools/mock_phone.py --fragment`，在同机的 iPad 模拟器里填写 `127.0.0.1`。如果要让真实 iPad 测试电脑提供的假手机服务，运行 `python3 Tools/mock_phone.py --host 0.0.0.0 --fragment`，App 填写电脑的局域网 IPv4，且两者须能互通。

服务端发送仓库内人工合成的 640×360 H.264 动态测试画面，终端打印触控/按键回传。它有意将协议包头切成多个 TCP 写入，验证半包场景。测试结束 Ctrl+C 关闭。该工具没有访问或模拟完整三星系统，因此成功只证明这条测试路径工作。

普通构建不需要 protobuf 编译器；已提交 Swift 模型。可选的 `Tools/regenerate_protos.sh` 需要本机 `protoc`，会下载并编译固定 1.28.2 的官方 SwiftProtobuf 插件，再从提交的 schema 重生成模型并运行测试。
