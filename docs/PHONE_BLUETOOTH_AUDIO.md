# 0.2.4 手机蓝牙音频

目标：三星手机直接连接汽车蓝牙播放声音，iPad 通过 Wi-Fi 接收画面与回传触控。

## 已确认的原因与修正

旧版本没有发送音频路径配置。该手机组件的默认路径为独立 CarLife 音频通道；iPad 又没有播放接收到的 PCM，因此会出现画面正常但没有声音。丢弃 PCM 不能使手机自动转向蓝牙。

0.2.4 在原有功能协商包 `0x18052` 中加入 `AUDIO_TRANSMISSION_MODE=1`，明确请求蓝牙音频路径。没有修改认证、私钥、手机权限或 Android 系统设置。iPad 仍不激活音频会话，也不播放或保存音频。

依据：

- Apollo-DuerOS `fddb0be12a24b501bee435a56be3f564a158fd39` 的 `CarLife-Android-Vehicle-V2.0/carlife-sdk/src/main/java/com/baidu/carlife/sdk/Configs.java` 明确说明 `AUDIO_TRANSMISSION_MODE` 的 0 为 CarLife 音频路径、1 为蓝牙路径。
- 本地已取得的三星百度 CarLife 8.6.6 APK（SHA-256 `b4e4c334ac6dd7418c1418ff72d2af5684447591625acf866e899f4f4a3b7eaf`）静态观察：`FeatureConfigManager.excute()` 处理该键，设置音频传输模式，值为 1 时调用音乐提供方的 `setBtAudio()`。
- `AudioUtil.isUSingBTForAudio()` 比较 `BLUE_TOOTH_MODE=1`；`PCMMediaManager.write()` 此时向手机 AudioTrack 写真实音频；`NaviTTSController.isUseHuPlay()` 此时不选择车机播放，`NaviAudioManager.sentNaviTTSPackage()` 不再向车机发送导航 PCM。

这些事实证明了该软件版本的配置处理路径，不代表已经在具体汽车上听到声音。我们没有将 `huBtAudioSupport` 改成 true；该字段不是上述传输模式的等价开关，iPad 也没有声明自己具备车机蓝牙音频接收能力。

## 三星车联还有独立的蓝牙声音通道开关

2026-12-10 的 0.2.4 真机跟进发现，仅设置 CarLife 的音频传输模式还不足以保证三星系统音频走蓝牙：

- iPad 日志确认本版已发送 `AUDIO_TRANSMISSION_MODE=1`，但用户反馈网易云音乐、导航均无声。
- 同次手机诊断中，蓝牙音箱已连接，音乐流未静音；音乐默认输出却为 `remote_submix(8000)`，由三星车联采集。断开车联后的采样恢复为 `bt_a2dp(80)`。
- 三星车联 3.2.00.38 自身还有 `pref_key_bluetooth_sound_channel`，默认 false。`common.util.p.b()` 读取该值；`F2.k.A()` 在开关开启且 A2DP 已连接时跳过音频采集。
- 三星投屏内的声音设置页面 `launcher.fragment.a0` 提供该开关；`a0(boolean)` 保存用户选择，开启且 A2DP 已连接时释放音频采集。该页面在百度 CarLife 连接模式下显示开关。

因此应同时开启 iPad 接收端的“声音由手机蓝牙播放”和**三星车联自身声音设置中的蓝牙声音通道**。后者需要在三星车联投屏界面内操作；iPad 的协议配置不会代替它更改手机应用的本地设置。无需修改 APK、私有权限或认证参数。开启后的实际音乐和导航声音仍待用户确认。

## 使用

1. 在三星手机蓝牙设置中连接汽车，开启该设备的“音频/媒体音频”；必要时在“媒体输出”选择汽车蓝牙。
2. 汽车音源切到蓝牙音乐，先确认手机普通音乐可以播放。
3. iPad 接入同一 WLAN 或手机热点，保持连接设置中的“声音由手机蓝牙播放”开启，然后连接 CarLife。
4. 在投屏内进入三星车联的声音/音量设置，开启蓝牙声音通道。它与 iPad 接收端开关是两个设置。
5. 分别检查车联音乐、导航播报。通话使用手机与汽车的蓝牙通话协议，本版未实现 iPad 通话或麦克风。

音频选项在下次连接时生效，连接中不可修改。关闭该选项恢复独立音频通道，用于兼容排查；由于 iPad 尚未实现 PCM 播放，关闭后仍可能无声。

## 调试与验证边界

7979 状态中的 `audioStatistics` 记录请求模式、媒体/TTS 包数和载荷字节数；不记录音频内容。`physicalBluetoothOutput` 为 `not_observed_by_receiver`，避免把一次配置发送当作实际蓝牙出声。

手机日志若显示 `KEY_AUDIO_TRANSMISSION_MODE = 1`，可证明该软件处理了模式请求，仍需手机实际输出路由及听感确认。新版只进行源码/工程检查和 GitHub 归档编译，不执行自动化测试。安装后的实际车载蓝牙输出待联调。
