<p align="center">
  <img src="Docs/media/cover.png" alt="CatCursor — Your favorite cat cursors, now on Mac." width="100%">
</p>

<p align="center">
  <b>让 Mac 的鼠标，也变成那只猫。</b><br>
  happycatdogt 的猫猫指针，现在可以在 macOS 上用了。
</p>

<p align="center">
  <a href="https://github.com/LCYLYM/CatCursor/releases/latest"><b>下载 / Download</b></a> ·
  <a href="#三步开始">开始使用</a> ·
  <a href="README.en.md">English</a> ·
  <a href="https://b23.tv/9GbiRGo">原作者 happycatdogt</a>
</p>

<p align="center">
  <img alt="Version 1.2.0" src="https://img.shields.io/badge/version-1.2.0-61733c?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/platform-macOS-34382e?style=flat-square">
  <a href="LICENSE-CODE.txt"><img alt="Code license MIT" src="https://img.shields.io/badge/code-MIT-61733c?style=flat-square"></a>
</p>

## 先看看猫

<img src="Docs/media/everyday.gif" alt="普通选择、后台工作、忙碌三种猫猫指针的原始动画" width="720">

<img src="Docs/media/details.gif" alt="深色背景上的文字选择、链接和移动指针动画" width="720">

<sub>预览由应用内的原始素材帧制作，放大展示；不是桌面录屏，也不是鼠标跟随延迟的演示。GIF 的计时精度与实际应用不同。</sub>

CatCursor 把 [happycatdogt](https://b23.tv/9GbiRGo) 的《普通的鼠标指针 V1.5（修复版）》带到 macOS。原作已有 Windows / Linux 版本，这个项目负责 Mac 上的显示、跟随、恢复和日常使用。

- **17 种指针，830 帧原始画面。** 保留完整动画，也可以固定使用自己最喜欢的一只。
- **试用后再留下。** 确认保留才保存使用状态；可以随时恢复系统指针。
- **登录后继续用。** 开启自启后自动应用已确认的设置，进程异常退出后尝试恢复运行。
- **关掉面板，猫还在。** 菜单栏随时打开设置；主动恢复或退出会停止自动替换。
- **新手引导。** 点击按钮，跟着五步提示完成实际试用和确认。

<img src="Docs/media/gallery.png" alt="全部 17 种猫猫指针素材及各自动画帧数" width="100%">

## 下载

| 你的 Mac | 安装包 | 最低构建目标 |
| :-- | :-- | :-- |
| Apple Silicon，M 系列 | [Apple Silicon DMG](https://github.com/LCYLYM/CatCursor/releases/download/v1.2.0/CatCursor-1.2.0-AppleSilicon.dmg) | macOS 11.0 |
| Intel | [Intel DMG](https://github.com/LCYLYM/CatCursor/releases/download/v1.2.0/CatCursor-1.2.0-Intel.dmg) | macOS 10.15 |
| 不确定 / 两种芯片都要 | [Universal DMG](https://github.com/LCYLYM/CatCursor/releases/download/v1.2.0/CatCursor-1.2.0-Universal.dmg) | 按芯片区分，同上 |

**已实机使用：Apple Silicon / macOS 26.5.2。** Intel 和旧系统尚未实机验证，最低构建目标不代表兼容性保证。完整重启登录、睡眠唤醒和切换用户也仍待设备验证。详见[验证范围](Docs/TESTING.md)。

## 三步开始

1. 打开 DMG，把 **CatCursor.app** 拖到 **Applications**，再从应用程序文件夹打开。
2. 使用默认的 **原始全帧 / 32 pt**，点击试用，移动鼠标看看效果。
3. 手感合适就**确认保留**；需要长期使用时勾选登录自启。之后关闭面板即可。

应用内点击 **新手引导**，可以跟着真实按钮走一遍。DMG 中另附完整的新手使用教程。

### 第一次被 macOS 拦住了？

当前发行包采用本地 ad-hoc 签名，尚未经过 Apple 公证。确认从本仓库 Release 下载后，先尝试打开一次，再到 **系统设置 → 隐私与安全性 → 仍要打开**，按系统提示确认。旧系统可在“系统偏好设置 → 安全性与隐私”中查找。[Apple 操作说明](https://support.apple.com/en-au/guide/mac-help/mh40616/mac)

<details>
<summary>可选：使用终端处理此应用的下载隔离属性</summary>

确认应用来源后，对安装到 Applications 的这一份执行：

```sh
xattr -d com.apple.quarantine "/Applications/CatCursor.app"
```

如果内部文件仍带有隔离属性，可对同一应用递归处理：

```sh
xattr -dr com.apple.quarantine "/Applications/CatCursor.app"
```

装在其他位置时替换路径，也可以把应用拖入终端插入路径。提示没有该属性，说明无需删除。此操作不等于 Apple 公证，也不能修复损坏或恶意文件；不需要关闭系统完整性保护。

</details>

## 想换回去，随时可以

| 操作 | 结果 |
| :-- | :-- |
| 关闭设置窗口 | 收起面板，保持皮肤 |
| 点击恢复，或按 **⌃⌥⌘R** | 恢复系统指针，停止自动替换 |
| 在应用中按 **⌘Q** | 恢复并退出，保活不会重新启用皮肤 |
| 取消登录自启 | 移除本应用的用户级自启服务 |
| 再次试用并确认 | 保存并继续使用皮肤 |

卸载前，先取消登录自启，再恢复并退出，最后将应用移到废纸篓。

## 它怎么工作的？

应用在透明、点击穿透的窗口中绘制皮肤，跟随鼠标位置，并隐藏当前连接的系统指针；工作进程与守护逻辑负责恢复。它会识别已支持的系统指针角色，固定模式则直接使用选定素材。17 种素材不代表每个应用中的所有自定义指针都能自动识别。

程序使用 macOS 私有光标接口，系统更新可能影响效果。保活针对进程退出；连续启用失败会停止重试。登录自动使用发生在用户进入桌面后，不作用于开机登录界面。

## 从源码构建

需要 macOS 与 Apple Command Line Tools。应用运行和普通构建不依赖 Python 第三方库。

```sh
git clone https://github.com/LCYLYM/CatCursor.git
cd CatCursor
bash Scripts/build.sh
bash Scripts/test.sh
python3 Tools/package_variants.py
```

产物位于 `dist/`。重新转换素材或生成 README 预览时才需要 Pillow；预览脚本为 `Tools/render_previews.py`。真实鼠标测试会临时改变指针，运行前请阅读[测试说明](Docs/TESTING.md)。

遇到问题可以[提交 Issue](https://github.com/LCYLYM/CatCursor/issues)，带上芯片、macOS 版本、应用版本和复现步骤；附图时只保留相关区域。

## 作者与许可

**鼠标原作：[happycatdogt](https://b23.tv/9GbiRGo)**<br>
**改装by [生鱼安乐](https://github.com/LCYLYM)**

谢谢原作者画出这些猫。这个项目做的是让 macOS 也能用上它们；鼠标形象与动画的版权属于原作者。

新增程序代码使用 [MIT 许可](LICENSE-CODE.txt)。鼠标素材、衍生图像、图标与预览遵循[原作者说明](Originals/公主の话.txt)：免费学习交流，传播请声明作者。**代码的 MIT 许可不覆盖素材，不授予出售或重新授权素材的权利。** 完整说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
