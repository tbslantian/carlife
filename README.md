# CarLifePad

Swift 原生 iPad 车机接收端实验工程。用 Windows 编辑源码，通过 Mac 上的 Xcode 编译、签名和安装。

**当前是 CarLife 1.0 的可联调实现，尚未完成 iPad 首帧与触控的完整真机验证。**
实机已验证：三星车联 3.2.00.38 / 百度 CarLife 8.6.6，在完成原生组件授权并启动服务后，Windows 受控接收端完成六通道、鉴权结果确认、功能配置、1280×720 视频协商并收到 H.264 首包。0.2.1 将同一握手顺序接入 iPad。手机必须先启动原生 CarLife 服务；仅连接热点不会启动它。挑战响应鉴权与 RSA/AES 内容加密仍未实现，拒绝结果不会作为成功放行。

## 已实现

- iPad 主动连接手机的六条 TCP 通道，选配第七条 DATA 通道。
- 每通道独立接收缓冲、8/12 字节大端包头解析、长度限制、发送队列上限。
- SwiftProtobuf 1.28.2、真实 CarLife 字段及消息 ID、旧版握手、视频协商、心跳、超时。
- H.264 Annex B、SPS/PPS/IDR、异步 VideoToolbox 解码、AVSampleBufferDisplayLayer 显示。
- 显示层只保留最新已解码画面；压缩视频发生丢帧时请求恢复并等待关键帧。
- 单指按下/移动/抬起/取消、去除黑边后的坐标映射、CarLife Home/Back 按键。
- 协商逻辑分辨率与实际视频尺寸分开保存，避免坐标缩放错误。
- 音频/语音通道持续读取消费，iPad 不激活音频会话、不播放声音。
- 手动手机 IP、可选 UDP 7999 发现、最多三次传输错误重连、前台常亮、日志导出。
- 0.1.1：先检查 CMD 7240、区分拒绝/超时、显示本机地址、防止误填 iPad IP、发现计数与独立超时、手机端诊断脚本。
- 0.2.0：iPad 前台局域网调试网页/HTTP 接口、Windows 实时日志客户端、手机无线 ADB 配对和诊断工具。
- 0.2.1：修正数字开发渠道格式，解析真实 bool 鉴权结果；三星模式按鉴权确认 → 功能配置 → 视频初始化的实测顺序执行。
- Python 模拟手机及人工合成的 H.264 测试片，可独立检查出画和触控链路。

## 在 Mac 上开始

把整个项目复制到 Mac，保留目录结构。不要只复制 `.xcodeproj`；无需复制 `.research/`。

```sh
cd /你的路径/CarLife+
bash Tools/check_on_mac.sh
open CarLifePad.xcodeproj
```

脚本依次检查工程、运行协议单元测试和视频解析测试、编译 iPad 模拟器版本。首次构建需要联网获取 SwiftProtobuf。正常编译不需要安装 `protoc`、CocoaPods 或 XcodeGen。

在 Xcode 中选择自己的 Team、唯一 Bundle ID 和真实 iPad，运行安装。完整步骤见 [Mac 编译与签名](docs/MAC_BUILD.md)。

也可通过 [GitHub Actions 只编译流程](docs/GITHUB_BUILD.md) 生成未签名 IPA，安装前另行签名。

## Windows 同时查看 iPad 和手机

在新版 App 点击“开启调试”，Windows 浏览器打开它显示的地址，输入本次密钥即可查看实时状态与日志。命令行使用 `python Tools/ipad_debug.py --host iPad地址 --follow`（将 `iPad地址` 换成数字 IPv4）。详见 [iPad 调试接口](docs/IPAD_DEBUG.md)。

三星手机需要在开发者选项中开启“无线调试”并授权配对。执行 `Tools/wireless_adb.py` 的 `pair`、`connect`、`diagnose` 子命令；各端口以手机页面显示为准，详见 [无线 ADB](docs/WIRELESS_ADB.md)。

## 先用模拟手机检查

在 Mac 终端运行：

```sh
python3 Tools/mock_phone.py --fragment
```

在同一 Mac 的 iPad 模拟器里打开 App，填写 `127.0.0.1`，保持默认选项，点击“连接手机”。预期：收到 640×360 测试画面；点击/滑动及 Home/Back 会在终端显示对应消息。`--fragment` 会故意把包头拆开传输。

要让真实 iPad 连接电脑上的模拟器：

```sh
python3 Tools/mock_phone.py --host 0.0.0.0 --fragment
```

两台设备接入同一局域网，App 填写电脑的局域网 IPv4。模拟服务无鉴权，只在可信测试网络运行，用完 Ctrl+C 停止。**模拟成功不证明三星兼容。**

## 再连接三星手机

若已经遇到六通道 `Connection refused / 61`，先看 [热点连接排查](docs/CONNECTION_TROUBLESHOOTING.md)，不用先改分辨率或重装 IPA。

1. 手机开启热点，iPad 加入；或两者加入允许设备互通的同一 Wi-Fi。
2. 打开三星车联中的 CarLife+ 无线连接入口。
3. App 填写**手机**的 IPv4。手机热点下通常可从 iPad 的 Wi-Fi 详情“路由器”地址获得。
4. 先选 1280×720，不选 DATA；连接失败后导出日志。
5. 如果手机需要七条通道，可断开后开启 DATA 再测试。

三星原生无线页面会检查蓝牙、WLAN/热点及首次使用授权。当前已验证的家用 WLAN 联调需要手机开启 WLAN/定位、关闭移动热点并连接蓝牙设备。若只有设置说明页面、7240 未开放，参考 [原生服务启动与实测握手](docs/SAMSUNG_HANDSHAKE.md)。

只有实际完成版本握手、视频协商、首帧解码和触控验证后，才能确认你的设备组合可用。初始申请分辨率不保证被手机接受。音频丢弃不会迫使手机走车载蓝牙，需要另测音乐、导航和通话路由。

## 文件布局

```text
CarLifePad.xcodeproj/          可直接由 Xcode 打开
App/                          SwiftUI 界面与会话协调
  Networking/                 TCP 客户端、UDP 发现
  Media/                      Annex B、硬解码、显示
  Input/                      触控捕获及坐标映射
  Diagnostics/                本地日志
Packages/CarLifeCore/          平台无关协议、Protobuf 与 XCTest
Tests/                        合成 H.264 素材、视频解析测试
Tools/                        工程生成、检查、模拟手机
docs/                         构建、协议边界与测试记录
```

## 验证状态

Windows 已完成：Swift 语法解析、PBX 工程结构验证、模拟手机的真实 TCP 握手/视频/输入回传测试、合成 H.264 素材有效性检查。协议包附带 XCTest，但本环境无 Swift/Xcode，**尚未执行 Swift 类型检查、Xcode 编译或 iPad/S26U 真机测试**。请在 Mac 运行上述检查脚本。

## 来源与许可

本项目采用 AGPL-3.0-only，保留 CarWithin / OpenXPlay 的参考来源；Protobuf schema 子集保留百度 Apache-2.0 声明。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [LICENSE](LICENSE)。
