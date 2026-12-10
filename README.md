# CarLifePad

Swift 原生 iPad 车机接收端实验工程。用 Windows 编辑源码，通过 GitHub Actions 只编译 IPA，签名后安装；也可使用 Mac 上的 Xcode。

**0.2.1 已在三星 SM-S9080 与 iPad 完成实际画面和触控验证；0.3.0 新增 iPad 原生车机首页、音浪全屏播放器及歌词，保留 CarLife 导航入口。**
实机版本：三星车联 3.2.00.38 / 百度 CarLife 8.6.6、iPadOS 26.7.1。家用局域网联调通过六通道、鉴权、1280×720 视频显示，用户确认点击、滑动和返回正常。手机必须先启动原生 CarLife 服务；仅连接热点不会启动它。此结果限于上述设备组合，0.2.2 的新增行为需要安装后复核。挑战响应鉴权与 RSA/AES 内容加密仍未实现，拒绝结果不会作为成功放行。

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
- 0.2.2：连接出画后自动全屏、浮动控制入口；触控 MOVE 合并、网络路径变化处理、视频积压恢复、分阶段性能统计和有界日志写入。实现说明见 [全屏与接收端改进](docs/RECEIVER_IMPROVEMENTS.md)。
- 0.2.3：默认按实际 iPad 显示区域申请分辨率（4:3 屏幕约为 1280×960）；默认完整拉伸铺满，面板可切换等比例/裁剪模式，触控同步映射。尺寸协商超时可一次回退 1280×720，不影响鉴权拒绝处理。
- 0.2.4：默认通过 `AUDIO_TRANSMISSION_MODE=1` 请求手机蓝牙音频路径，iPad 只显示画面。手机必须先连接汽车蓝牙并选为媒体输出；实际音乐、导航播报与通话路由需分别确认，详见 [手机蓝牙音频](docs/PHONE_BLUETOOTH_AUDIO.md)。
- 0.2.5：默认保持画面比例，显式提供裁剪/拉伸模式；启动和回前台自动发现，按网络记忆成功手机，使用广播或热点网关候选并串行退避连接；手动断开会暂停。详见 [自动连接与显示比例](docs/AUTOMATIC_CONNECTION.md)。
- 0.2.6：独立音浪卡片，首次粘贴配对链接，之后显示歌名、封面、进度并支持播放/暂停/切歌；声音继续走手机当前输出。需安装包含局域网遥控功能的音浪 Android 版本。详见 [音浪配对与使用](docs/YINLANG_REMOTE.md)。
- 0.3.0：默认进入原生车机首页，点音浪卡片进入全屏播放器与同步歌词；音乐页显示手机播放队列和“我喜欢”，支持选歌与拖动进度。设置集中管理配对、连接和诊断，CarLife 画面独立切换。需音浪 Android 0.8.40。见 [原生首页与 Mac 接手编译](docs/NATIVE_MUSIC_HANDOFF.md)。
- Python 模拟手机及人工合成的 H.264 测试片，可独立检查出画和触控链路。

## 在 Mac 上开始

把整个项目复制到 Mac，保留目录结构。不要只复制 `.xcodeproj`；无需复制 `.research/`。

```sh
cd /你的路径/CarLife+
python3 Tools/generate_project.py
open CarLifePad.xcodeproj
```

以上命令生成并打开工程，不运行测试。首次构建需要联网获取 SwiftProtobuf。正常编译不需要安装 `protoc`、CocoaPods 或 XcodeGen。`Tools/check_on_mac.sh` 是包含测试的另一个可选检查脚本，不属于 GitHub 编译流程。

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

在同一 Mac 的 iPad 模拟器里打开 App，展开“手动 IP 与网络信息（备用）”，填写 `127.0.0.1`，点击“按此 IP 连接”。预期：收到 640×360 测试画面；点击/滑动及 Home/Back 会在终端显示对应消息。`--fragment` 会故意把包头拆开传输。

要让真实 iPad 连接电脑上的模拟器：

```sh
python3 Tools/mock_phone.py --host 0.0.0.0 --fragment
```

两台设备接入同一局域网，App 填写电脑的局域网 IPv4。模拟服务无鉴权，只在可信测试网络运行，用完 Ctrl+C 停止。**模拟成功不证明三星兼容。**

## 再连接三星手机

若已经遇到六通道 `Connection refused / 61`，先看 [热点连接排查](docs/CONNECTION_TROUBLESHOOTING.md)，不用先改分辨率或重装 IPA。

1. 手机开启热点，iPad 加入；或两者加入允许设备互通的同一 Wi-Fi。
2. 打开三星车联中的 CarLife+ 无线连接入口。
3. 打开 iPad App，默认自动发现并连接。前台等待期间无需重复点击；成功设备会按网络记住。
4. 首次没有收到广播且没有已知地址时，展开备用项填写**手机** IPv4。手机热点下可从当前网关候选或 Wi-Fi 详情的“路由器”地址获得。默认自动尺寸、不选 DATA；连接失败后导出日志。
5. 如果手机需要七条通道，可断开后开启 DATA 再测试。

三星原生无线页面会检查蓝牙、WLAN/热点及首次使用授权。当前已验证的家用 WLAN 联调需要手机开启 WLAN/定位、关闭移动热点并连接蓝牙设备。若只有设置说明页面、7240 未开放，参考 [原生服务启动与实测握手](docs/SAMSUNG_HANDSHAKE.md)。

只有实际完成版本握手、视频协商、首帧解码和触控验证后，才能确认你的设备组合可用。初始申请分辨率不保证被手机接受。0.2.4 默认请求手机蓝牙音频，而不是依靠 iPad 丢弃音频来改变路由；音乐、导航和通话的最终输出仍需分别确认。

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

0.2.1 已通过 GitHub Xcode 归档编译，并在上述三星手机与 iPad 上完成显示及触控联调；Windows 同时读取 iPad 调试接口和手机无线 ADB。S26 Ultra、音频路由及长时间稳定性尚未验证。0.2.2 保持 GitHub 只编译、不执行自动化测试；版本相关的编译与实机记录见 [验证记录](docs/VALIDATION.md)。

## 来源与许可

本项目采用 AGPL-3.0-only，保留 CarWithin / OpenXPlay 的参考来源；Protobuf schema 子集保留百度 Apache-2.0 声明。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) 与 [LICENSE](LICENSE)。
