<p align="center">
  <img src="Docs/media/cover.png" alt="CatCursor — Your favorite cat cursors, now on Mac." width="100%">
</p>

<p align="center">
  <b>让 Mac 的鼠标，也变成那只猫。</b><br>
  happycatdogt《普通的鼠标指针 V1.7》macOS 版 · 系统光标层 30 fps 全帧与轻量 24 帧双模式。
</p>

<p align="center">
  <a href="https://github.com/LCYLYM/CatCursor/releases/latest"><b>下载 / Download</b></a> ·
  <a href="#怎么选模式">模式说明</a> ·
  <a href="README.en.md">English</a> ·
  <a href="https://b23.tv/9GbiRGo">原作者 happycatdogt</a>
</p>

<p align="center">
  <img alt="Source 2.1.5" src="https://img.shields.io/badge/source-2.1.5-61733c?style=flat-square">
  <img alt="macOS" src="https://img.shields.io/badge/platform-macOS-34382e?style=flat-square">
  <a href="LICENSE-CODE.txt"><img alt="Code license MIT" src="https://img.shields.io/badge/code-MIT-61733c?style=flat-square"></a>
</p>

## 先看看猫

<img src="Docs/media/everyday.gif" alt="普通选择、后台工作、忙碌三种猫猫指针的原始动画" width="720">

<img src="Docs/media/details.gif" alt="深色背景上的文字选择、链接和移动指针动画" width="720">

<sub>预览由应用内的 V1.7 原始素材帧制作，放大展示；GIF 帧时长与系统实际渲染存在细微差异。</sub>

CatCursor 2.1.5 将 [happycatdogt](https://b23.tv/9GbiRGo) 的《普通的鼠标指针 V1.7》完整带到 macOS，全面升级为 **系统光标层 30 fps 全帧原位直写引擎**，告别浮窗遮挡、录屏拖卡与扫字频闪。

- **V1.7 全量 17 种角色、1,128 帧原始画面**：含普通猫 206 帧与双斜向 150 帧动态缩放指针，对齐 V1.7 精确点击热点。
- **系统全帧 30 fps 引擎（默认，原「完整全帧」）**：彻底移除悬浮窗与 `CGDisplayHideCursor`，改为「17 角色原子首帧防闪烁底座 + 活跃系统槽位 30 fps 原位直写 + 跨进程零闪烁防回跳 + 静止防死斗」（对未覆盖槽位或自定义网页 CSS 光标自动无缝回退私有单帧流）。光标移动 100% 由 macOS `WindowServer` 原生驱动，在 Skydive 录屏拖动、高速扫过文字、蓝牙/控制中心与触控 ID 系统授权弹窗下均保持 30 fps 原画全帧（普通猫 206 帧）丝滑跟手、不闪不定格、零盲点，同时完整支持全桌面固定单只猫。
- **一键切换轻量 24 帧模式（原「稳定原生」）**：一次性向 macOS 注册 29 个系统光标槽位，零后台换帧，内置运动感知清晰 24 帧采样与唤醒/切屏自愈补刷。
- **安全可逆**：20 秒试用自动还原、三态槽位核验与原子备份日志、独立 `--guardian` 崩溃零残留守护、菜单栏一键暂停让位、密码框安全输入保护（离开密码框自动延后生效）、UU 远程自动让位、⌃⌥⌘R 全局恢复、可选登录自启。

<img src="Docs/media/gallery.png" alt="全部 17 种猫猫指针素材及各自动画帧数" width="100%">

## 怎么选模式

| 模式 | 特点 | 推荐场景 |
| :-- | :-- | :-- |
| **系统全帧（默认）** | 运行在 macOS 系统光标层，零悬浮窗、零隐藏真光标；17 角色原子首帧防闪烁底座 + 活跃系统槽位原位 30 fps 完整 1,128 帧原画（普通猫 206 帧），支持固定单只猫；Skydive、高速扫字、控制中心与触控 ID 全程丝滑不闪无盲点 | 日常主力使用，兼顾完整 30 fps 原画动画、固定单只猫与重负载跟手度 |
| **轻量 24 帧** | 仅一次性注册系统原生硬件指针（29 槽位，运动优化清晰 24 帧），零后台换帧、零驻留轮询 | 不需要 206 帧完整长动画、希望彻底零后台换帧 |

受 macOS 原生单槽 24 帧上限限制，轻量 24 帧模式默认做了运动感知清晰采样（压缩长静止发呆帧，保持清晰不拖影）；若希望还原原速 24 帧或静态首帧，可在面板右上角“更多”菜单切换。

### 2.1.5 架构升级：控制中心、触控 ID 与系统截屏

从 **2.1.5** 起，「系统全帧」不再绘制独立浮窗，也不再隐藏系统光标，而是全程直接运行在 macOS 系统光标层：

- **蓝牙、控制中心与菜单栏**：与普通桌面处于同一系统光标层，划过菜单栏、打开控制中心、切换蓝牙设备或拖动音量滑块无需任何模式切换，零闪烁、零延迟。
- **触控 ID 与系统授权弹窗**：因从不隐藏系统指针，在触控 ID、`SecurityAgent` 与权限确认框上天然零盲点；遇到安全输入（密码框）或安全层接管指针时自动静默退避，离开后自动续播。
- **截屏与第三方录屏边界**：大小滑块右侧的「系统截屏时保留猫猫」默认关闭——在 macOS 自带截屏（`screencaptureui`）启动时自动原子还回原系统指针，勾选后保留猫猫。因系统光标层本身共享系统光标采集通路（`sharing=1`），第三方录屏工具（如 Skydive、OBS）是否拍到猫猫取决于对方录屏软件的「显示鼠标指针」选项，本开关不拦截第三方录屏；若需确保录屏画面完全不含猫猫，请先从菜单栏点「暂停让位」。

### 摇动鼠标指针以定位

系统全帧与轻量 24 帧均直接运行在系统光标层，摇动放大完全由 macOS 原生辅助功能接管，点击热点准确且零额外占用。可在[系统设置的“无障碍 → 显示”](https://support.apple.com/zh-cn/guide/mac-help/mchlp2920/mac)中开关「摇动鼠标指针以定位」。

### UU 远程与 Skydive

- **UU 远程安全让位**：两种模式检测到 UU 被控服务保持显示器唤醒时，都会立即停止换帧、清理私有光标并原子还原系统原指针（菜单栏显示让位原因，电脑和手机主控均可触发）。信号消失后至少等待 5 秒并二次确认再自动恢复已保留的配置；手动暂停始终优先，试用中断需重新启用，选择「恢复系统指针」或按 `⌃⌥⌘R` 可取消自动恢复。检测依赖间接信号，远程看不到指针时可按 `⌃⌥⌘R` 还原，或在支持的 UU 主控端试用「使用被控端鼠标」。
- **Skydive 全程 30 fps 不卡顿**：2.1.5 不再因 Skydive 活动撤下猫猫或降帧。由于光标坐标已 100% 由 `WindowServer` 原生驱动，无论 Skydive 处于活跃操作还是暂停挂起状态，拖动窗口与 206 帧 30 fps 动画均保持全帧顺滑。若同时接入 UU 远程，仍优先为 UU 原子让位，UU 结束后自动恢复。

## 下载

[2.1.5 发布说明与 SHA-256 校验文件](https://github.com/LCYLYM/CatCursor/releases/tag/v2.1.5) · 不确定芯片型号时，下载通用版即可。

| 你的 Mac | 安装包 | 最低构建目标 |
| :-- | :-- | :-- |
| Apple Silicon（M 系列） | [Apple Silicon DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.5/CatCursor-2.1.5-AppleSilicon.dmg) | macOS 11.0 |
| Intel | [Intel DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.5/CatCursor-2.1.5-Intel.dmg) | macOS 10.15 |
| 通用双架构 | [Universal DMG](https://github.com/LCYLYM/CatCursor/releases/download/v2.1.5/CatCursor-2.1.5-Universal.dmg) | 按芯片区分，同上 |

**已实机验证：Apple Silicon / macOS 27.0.1（系统全帧 30 fps 原位直写、高速扫字零频闪、Skydive 录屏拖动、控制中心/触控 ID、轻量 24 帧、原子备份恢复及安全事务）。** Intel 与旧系统仍待对应设备验证；详情见 [Docs/TESTING.md](Docs/TESTING.md)。

## 三步开始

1. 打开 DMG，将 **CatCursor.app** 拖入 **Applications**，推出安装包后从应用程序打开。
2. 保持默认 **系统全帧**（或一键切到 **轻量 24 帧**），滑动调整尺寸（24 / 32 / 40 / 48 / 64 pt），点击 **启用猫猫指针**。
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
| 暂停让位（主面板或菜单栏） | 临时原子还原系统原指针，不改动登录自启配置 |
| 恢复原指针 / **⌃⌥⌘R** | 还原系统原指针并停止自动启用 |
| **⌘Q** / 恢复并退出 | 恢复系统原指针、清理私有帧并彻底退出 |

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
