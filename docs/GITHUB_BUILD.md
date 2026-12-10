# GitHub 云端构建 IPA

仓库：[tbslantian/carlife](https://github.com/tbslantian/carlife)。构建入口为 [.github/workflows/build-ios.yml](../.github/workflows/build-ios.yml)，在 GitHub 的 macOS 15 托管环境中使用预装 Xcode。

按本次要求，CI **只解析依赖、编译归档和打包，不运行测试**。工作流没有调用 `xcodebuild test`、`swift test`、Python 测试或 `Tools/check_on_mac.sh`。构建成功仅表示工程编译、归档和打包成功，不能证明三星手机已经能与 iPad 连接。

## 触发构建

- 推送提交到 `main` 分支后，自动开始构建。
- 手动构建：打开 [Actions](https://github.com/tbslantian/carlife/actions)，选择 **Build unsigned iPad IPA**，点击 **Run workflow**，选择 `main` 后运行。
- 如果 GitHub 提示 Actions 未启用，先在仓库的 Actions 页面启用工作流。

工作流使用共享方案 `CarLifePad`，执行 Release 配置的 `xcodebuild archive`，目标为 `generic/platform=iOS`。构建关闭代码签名，不需要配置 Apple 账号、证书、描述文件或 GitHub Secrets。运行日志包含实际 Xcode 版本，便于定位托管环境更新后的构建差异。

## 下载产物

进入对应的 Actions 运行详情，滚动到页面下方 **Artifacts**：

- **CarLifePad-unsigned-ipa**：下载并解压后得到 `CarLifePad-unsigned.ipa` 和 `CarLifePad-unsigned.ipa.sha256`。
- **CarLifePad-build-log**：包含 `build.log`；即使依赖解析或编译失败，工作流也会尝试上传日志。

产物默认保留 14 天。构建失败时不会生成 IPA，请先下载日志查看首个具体错误；也可展开失败的 Actions 步骤直接查看。

在 Windows PowerShell 中校验 IPA：

```powershell
Get-FileHash .\CarLifePad-unsigned.ipa -Algorithm SHA256
Get-Content .\CarLifePad-unsigned.ipa.sha256
```

比较两处的 SHA-256 值，大小写不影响结果。macOS 可在解压目录运行：

```sh
shasum -a 256 -c CarLifePad-unsigned.ipa.sha256
```

## 安装到 iPad

`CarLifePad-unsigned.ipa` 是**未签名的设备构建包，不能直接安装到普通 iPad**。需要使用自己的有效签名方式对 App 及其嵌入组件签名后再安装；签名工具还需要处理相应描述文件和权限。当前工程最低系统版本为 iPadOS 16。

如果通过 Mac 上的 Xcode 调试安装，仍可直接打开工程、选择自己的 Team 和 iPad 后运行，详见 [Mac 编译与签名](MAC_BUILD.md)。云端构建不会把个人签名材料写入仓库或产物。

## 工作流依赖

使用 GitHub 官方 Actions，并固定到已核对的提交：

- [actions/checkout v6.1.0](https://github.com/actions/checkout/tree/d23441a48e516b6c34aea4fa41551a30e30af803)
- [actions/upload-artifact v6.0.0](https://github.com/actions/upload-artifact/tree/b7c566a772e6b6bfb58ed0dc250532a479d7789f)

工作流只授予仓库内容读取权限，拉取源码后不保留 Git 凭据。修改后的构建定义提交到 `main` 即会再次触发构建。
