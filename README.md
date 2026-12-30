<p align="center">
  <img src="Docs/media/cover.png" alt="CatCursor — Your favorite cat cursors, now on Mac." width="100%">
</p>

<p align="center">
  <b>让 Mac 的鼠标，也变成那只猫。</b><br>
  happycatdogt《普通的鼠标指针 V1.7》macOS 版 · 原生稳定与完整全帧双引擎。
</p>

<p align="center">
  <a href="https://github.com/LCYLYM/CatCursor/releases/latest"><b>下载 / Download</b></a> ·
  <a href="#怎么选模式">模式说明</a> ·
  <a href="README.en.md">English</a> ·
  <a href="https://b23.tv/9GbiRGo">原作者 happycatdogt</a>
</p>

<p align="center">
  <img alt="Source 2.1.4" src="https://img.shields.io/badge/source-2.1.4-61733c?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/platform-macOS-34382e?style=flat-square">
  <a href="LICENSE-CODE.txt"><img alt="Code license MIT" src="https://img.shields.io/badge/code-MIT-61733c?style=flat-square"></a>
</p>

## 先看看猫

<img src="Docs/media/everyday.gif" alt="普通选择、后台工作、忙碌三种猫猫指针的原始动画" width="720">

<img src="Docs/media/details.gif" alt="深色背景上的文字选择、链接和移动指针动画" width="720">

<sub>预览由应用内的 V1.7 原始素材帧制作，放大展示；GIF 帧时长与系统实际渲染存在细微差异。</sub>

CatCursor 2.1 将 [happycatdogt](https://b23.tv/9GbiRGo) 的《普通的鼠标指针 V1.7》带到 macOS，补齐双斜向动态调整指针与修正热点，同时整合原生系统光标注册与加固后的完整全帧皮肤引擎。

- **V1.7 全量 17 种角色、1,128 帧原始画面**：新增双斜向 150 帧动画，对齐 V1.7 精确点击热点。
- **默认完整全帧模式**：30 fps 完整播放全部 1,128 帧动画并支持固定单只猫，内置不卡边缘、任务栏与切换应用防掉线、安全输入自动让位和截图显示选项。
- **一键切换稳定原生模式**：直接向 macOS 注册指针，使用 24 帧动画。无需悬浮窗，也不隐藏系统指针。检测到 UU 被控信号时会还原原来的指针。
- **安全可逆**：20 秒试用自动还原、原子备份与独立崩溃守护、菜单栏一键暂停让位、⌃⌥⌘R 全局恢复、可选登录自启。

<img src="Docs/media/gallery.png" alt="全部 17 种猫猫指针素材及各自动画帧数" width="100%">

## 怎么选模式

| 模式 | 特点 | 推荐场景 |
| :-- | :-- | :-- |
| **完整全帧（默认）** | 30 fps 完整播放 V1.7 原作 1,128 帧动画，支持“固定单只猫”全桌面常驻，可选择截图时是否显示猫猫 | 想要最流畅的完整 206 帧猫猫动画或固定单只猫 |
| **稳定原生** | 系统原生硬件指针（29 槽位），不隐藏真光标、极低占用，内置运动优化清晰 24 帧与休眠/切屏自动补刷 | 特殊截图工具、跨屏拖拽、希望避免悬浮窗 |

受 macOS 原生光标接口 24 帧上限限制，原生模式无法直接播放 206 帧；CatCursor 默认对原生 24 帧做了运动感知清晰采样（压缩长静止发呆帧，保持清晰不拖影），若希望还原原速 24 帧或静态首帧可在面板右上角“更多”菜单切换。

**源码 2.1.1** 修复了从完整全帧切到稳定原生时旧猫猫可能留在桌面的问题。现在会先从系统窗口列表确认旧窗口已经撤下，再启用原生指针。全帧模式在鼠标静止时减少重复检查，预览面板不可见时停止动画定时器。

完整全帧模式保留 macOS 公开的最高窗口层级。系统报告猫猫被完全遮挡时，会先重新置前，仍被遮挡就交还系统指针，移开后恢复。系统授权提示仍可能显示原生箭头。

### 控制中心与截图

从 **2.1.4** 起，鼠标进入菜单栏时，完整全帧就会把正在播放的猫猫交给 macOS 的光标层显示。点开控制中心、调音量或选蓝牙设备时，系统直接跟踪移动，保留动画、大小和点击位置。离开菜单栏并收起面板后，猫猫会回到桌面浮窗。固定猫猫的选择始终保留。

大小滑块右侧的「截图时显示猫猫」默认关闭。勾选后允许完整全帧的猫猫出现在截图中，切换后立即生效。在菜单栏、控制中心和稳定原生模式下，能否截到光标还取决于截图工具的「显示鼠标指针」设置。单窗口截图通常不会包含独立浮窗，部分第三方工具也可能忽略窗口共享设置。需要确保画面没有猫猫时，请先从菜单栏暂停。

### 摇动鼠标指针以定位

从 **2.1.3** 起，完整全帧模式下快速来回晃动鼠标或在触控板上来回滑动，猫猫会临时放大到 3 倍，随后缩回设置的大小。点击位置保持不变，按住鼠标拖拽时不会放大。可在[系统设置的“无障碍 → 显示”](https://support.apple.com/zh-cn/guide/mac-help/mchlp2920/mac)中关闭这项功能。稳定原生模式继续交给 macOS 处理。

### UU 远程和 Skydive

从 **2.1.2** 起，稳定原生和完整全帧都会在检测到 UU 被控服务保持显示器唤醒时让位。稳定原生还原原来的指针，完整全帧撤下猫猫并释放隐藏。菜单栏显示让位原因。手机和电脑都可能触发。

切换设备或短暂重连时，猫猫会等至少 5 秒，并再次确认信号已经消失。只有之前确认过的设置会自动恢复。手动暂停会保留，试用中断后需重新启用。选择“恢复系统指针”可取消自动恢复。

完整全帧还会在识别到 Skydive 发出的全局鼠标操作后让位约 3 秒。与 UU 同时使用时，两种信号都结束后才会恢复。

检测依赖间接信号，无法覆盖所有远控环境。远程看不到指针时，可在被控 Mac 上按 ⌃⌥⌘R 还原。如果仍能点击但看不到指针，可在支持该选项的 UU 主控端试用“使用被控端鼠标”。

## 下载

[2.1.4 发布说明与 SHA-256 校验文件](https://github.com/LCYLYM/CatCursor/releases/tag/v2.1.4) · 不确定芯片型号时，下载通用版即可。

| 你的 Mac | 安装包 | 最低构建目标 |
| :-- | :-- | :-- |
| Apple Silicon（M 系列） | [Apple Silicon DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.4/CatCursor-2.1.4-AppleSilicon.dmg) | macOS 11.0 |
| Intel | [Intel DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.4/CatCursor-2.1.4-Intel.dmg) | macOS 10.15 |
| 通用双架构 | [Universal DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.4/CatCursor-2.1.4-Universal.dmg) | 按芯片区分，同上 |

**已实机验证：Apple Silicon / macOS 27.0.1（原生与皮肤路径、回读恢复及安全事务）。** Intel 与旧系统仍待对应设备验证；详情见 [Docs/TESTING.md](Docs/TESTING.md)。

## 三步开始

1. 打开 DMG，将 **CatCursor.app** 拖入 **Applications**，推出安装包后从应用程序打开。
2. 保持默认 **完整全帧**（或一键切到 **稳定原生**），滑动调整尺寸（24 / 32 / 40 / 48 / 64 pt），点击 **启用猫猫指针**。
3. 20 秒内移动点击确认手感后，点击 **保留使用**；右上角闪电图标可开关登录自启。关闭面板后猫猫留在菜单栏持续运行。

### 第一次被 macOS 拦住了？

发行包使用本地 ad-hoc 签名，未做 Apple 公证。确认从本仓库 Release 下载后，先尝试打开，再到 **系统设置 → 隐私与安全性 → 仍要打开**。也可以在终端对已拖入 Applications 的应用移除隔离属性：

```sh
xattr -dr com.apple.quarantine "/Applications/CatCursor.app"
```

## 随时暂停、恢复与卸载

| 操作 | 结果 |
| :-- | :-- |
| 关闭主窗口 | 收起到菜单栏，猫猫继续生效 |
| 暂停让位（主面板或菜单栏） | 临时切回系统原指针，不改动登录自启配置 |
| 恢复原指针 / **⌃⌥⌘R** | 还原系统原指针并停止自动启用 |
| **⌘Q** / 恢复并退出 | 恢复系统原指针并彻底退出 |

卸载前，先关闭右上角登录自启图标，执行“恢复并退出”，再将应用拖入废纸篓。

## 从源码构建与审计

需要 macOS 与 Apple Command Line Tools。构建与运行不依赖第三方 Python 库。

```sh
git clone https://github.com/LCYLYM/CatCursor.git
cd CatCursor
bash Scripts/build.sh
bash Scripts/test.sh
python3 Tools/package_variants.py
python3 Tools/privacy_audit.py --app dist/CatCursor.app
```

产物位于 `dist/`。重新转换 V1.7 原始素材或生成预览图时才需要 Pillow（`Tools/convert_assets.py`、`Tools/build_smooth.py`、`Tools/render_previews.py`）。

## 作者与许可

**鼠标原作：[happycatdogt](https://b23.tv/9GbiRGo)**<br>
**改装 by [生鱼安乐](https://github.com/LCYLYM)**

新增程序代码采用 [MIT 许可](LICENSE-CODE.txt)。指针素材、衍生图片、图标与预览遵循[原作者说明](Originals/公主の话.txt)：免费学习交流，传播请声明作者，不可商用。**代码 MIT 许可不覆盖素材版权。** 详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
