# 三星热点连接排查（0.1.1）

## 这次日志能确认什么

用户实测旧版 IPA 时，对 `10.217.218.73` 与 `10.74.49.12` 的六路连接均返回 `ECONNREFUSED / 61`。当时没有 TCP 成功、CarLife 握手或视频帧证据。该错误描述连接被拒绝，可能来自未监听的端口、错误的目标地址或主动拒绝的网络策略；不能单凭地址段判断它是不是手机的热点地址。

`UDP 7999 发现已启动` 仅代表 iPad 开始监听，不代表已经找到手机。连接热点、监听发现报文、启动手机车联引擎是不同步骤。之前“同一热点加固定端口就能连接三星”的设想尚未获得实机验证。

## 先核对地址，不需要重新编译

当前拓扑是 **三星手机开热点 → iPad 加入热点**。

1. 在 iPad 打开「设置 → Wi-Fi → 三星热点右侧 ⓘ」。
2. 记录“IP 地址”和“路由器”。“IP 地址”属于 iPad；在这个拓扑下，“路由器”通常是手机的热点侧地址。
3. 将“路由器”作为候选手机地址。它提供了网络入口，并不能保证该地址上已经运行 CarLife 服务。不要用手机蜂窝网络的地址替代热点地址。
4. 打开三星车联 → 百度 CarLife+。已收到的截图只显示“WLAN 连接”和“无线热点连接”两个入口，未显示入口内的操作说明。请保存实际使用入口的内页截图，按其说明操作。
5. 回到前台的 CarLifePad 再连接，导出日志。若 CMD 7240 仍被拒绝，先检查手机服务监听，不需要反复修改分辨率。

0.1.1 会显示活动的本机 IPv4 接口，真机误填本机地址时阻止连接。接口名称不用于推断手机热点地址，App 不自动猜测网关。

## 从 Windows 检查手机端服务

这一步只需 USB 调试做诊断，日常投屏仍以无线网络为目标。使用你已有的 Android Platform Tools，连接手机，解锁并允许 USB 调试。退出正在进行的投屏会话。

在项目根目录运行（把 ADB 路径换成实际路径）：

```powershell
python Tools/diagnose_phone.py --adb "C:\Android\platform-tools\adb.exe" --output phone-before.json
```

保持连接 USB，在手机进入实际的 CarLife 无线连接内页后，再运行：

```powershell
python Tools/diagnose_phone.py --adb "C:\Android\platform-tools\adb.exe" --output phone-wireless.json
```

若 ADB 已在 PATH，省略 `--adb`。多设备时脚本要求 `--serial` 明确选择，不会自行选择一台设备；序列号不写入报告。脚本只读取手机 IPv4、相关监听端口和两个车联包的版本字段；不安装或启动应用，不修改设置，不建立端口转发。

默认不进行网络连接测试。可在确认地址后显式添加 `--host 手机热点IP`，从电脑检测固定的六个 CarLife TCP 端口（`--include-data` 额外检测 9440）。每端口最多等待 2 秒，没有应用数据发送；电脑必须也能访问该热点网络。这会短暂建立和关闭连接，测试后应退出并重新进入手机无线流程再试 iPad。电脑的结果不能代替 iPad 的网络路径。

## 如何解释报告

| 观察 | 后续方向 |
| --- | --- |
| 7240 没有观察到监听 | 比较进入无线内页前后，查明原生车联引擎的启动条件；有权限/解析错误时结果仍未知 |
| 7240 仅有 `127.0.0.1` / `::1` 监听 | 这条监听限于手机本机；需要评估手机转发桥，不能靠修改 iPad 的 TCP 包头解决 |
| 7240 绑定热点地址或 `0.0.0.0` | 检查 iPad 填写地址、网络访问限制，以及进入连接内页后服务是否仍存活 |
| 只有 IPv6 通配监听 `::` 或 `*` | 是否接受 IPv4 未确认，需实际检测 |
| TCP 成功但握手失败 | 才开始分析协议版本、功能协商或鉴权 |
| 出现视频包但无解码帧 | 再分析 H.264 封装与 SPS/PPS/IDR |

## 已交叉核查的开源依据

- [CarWithin / CarLifeOutput.swift](https://github.com/xmz28/CarWithin/blob/7b3a5b697442d7e59028ff777a72aff5b3e5e0c3/App/CarLifeOutput.swift)：发送端监听 TCP 七通道，通过 UDP 7999 让接收端连接回来。不能由此推断三星的无线启动条件。
- [CarPToCarL-Samsung README](https://github.com/HUSTer2013/CarPToCarL-Samsung/blob/eed474465f13f745b433b6fc11afa2c6881163b1/README.md)：报告国行 S24 → DiPlay 的画面/触控验证，不是 S26 → iPad 的验证。
- [三星参考实现的 CarLifeHijack](https://github.com/HUSTer2013/CarPToCarL-Samsung/blob/eed474465f13f745b433b6fc11afa2c6881163b1/app/src/main/java/io/github/shaonialife/carptocar/carlife/CarLifeHijack.kt)：要求用户进入原生无线流程，再探测本机 `127.0.0.1:7240`。使用回环地址连接不证明原生服务只绑定回环。
- [三星参考实现的 CarLifeHuClient](https://github.com/HUSTer2013/CarPToCarL-Samsung/blob/eed474465f13f745b433b6fc11afa2c6881163b1/app/src/main/java/io/github/shaonialife/carptocar/carlife/CarLifeHuClient.kt)：采用协议 3.0 和进一步的特征/模块协商；当前 CarLifePad 仍为旧版 1.0。这是 TCP 连通后需要验证的下一层兼容问题。

## 0.1.1 本次修改

- CMD 7240 先连接，成功后再连接其他通道，各阶段单独超时。
- 拒绝和权限错误立即反馈，含目标 IP 和端口；初始拒绝不反复自动重试。
- UDP 发现单独计时、避免重复启动，记录收到/识别/忽略数量。
- 显示 iPad 本机地址并检查误填；进入设置查看地址时保留之前的失败原因。
- 添加上述手机诊断脚本与报告。

**本更新改善定位与错误处理，没有实现尚未证实的三星无线启动/鉴权，也没有宣称修好 S26 的实际连接。** 可先用旧 IPA 核对地址并收集手机报告，再决定是否编译新版本。
