# Testing · 验证范围（2.1.3）

## 自动化与本机验证命令

```sh
# 1. 通用架构构建、脱敏门禁、素材自检与 C 安全事务（UBSan）
bash Scripts/build.sh

# 2. 离线资产包完整性与 C 安全测试
bash Scripts/test.sh

# 3. 打包 Universal / AppleSilicon / Intel 三版 DMG
python3 Tools/package_variants.py

# 4. 开源脱敏全面审计
python3 Tools/privacy_audit.py --app dist/CatCursor.app \
  --dmg dist/CatCursor-2.1.3-Universal.dmg \
  --dmg dist/CatCursor-2.1.3-AppleSilicon.dmg \
  --dmg dist/CatCursor-2.1.3-Intel.dmg
```

真实系统光标冒烟测试（会短暂切换并还原指针）：

```sh
clang -fobjc-arc -framework Cocoa Tests/cursor_surface_probe.m -o build/cursor_surface_probe
python3 Tests/test_skin_live.py --allow-cursor-changes --section quick
python3 Tests/test_skin_live.py --allow-cursor-changes --section recovery
```

## 验证覆盖矩阵

| 验证项 | 说明 |
| :-- | :-- |
| Apple Silicon / macOS 27.0.1 原生注册与独立回读 | 实机验证 `Arrow / ArrowS / IBeam / cursor.*` 注册、消费者同步与像素级还原 |
| Apple Silicon / macOS 27.0.1 皮肤全帧与恢复 | 实机验证 17 角色、20s 超时、心跳中断与崩溃恢复 |
| 截图 / 多屏拖拽 / UU 远程等真实第三方软件交互 | 需在实际桌面与远控客户端中人工验收 |
| Intel 真机与旧 macOS 版本 | 仅具备构建目标（Intel 10.15 / Apple Silicon 11.0），待对应设备实测 |
| 完整重启登录 / 物理休眠唤醒 | 需在目标设备上实测生命周期恢复 |

### 2.1.3 摇动定位

下方 ControlProbe 默认只测试手势识别与缩放时序，包括快速换向、单向移动、微抖、慢速往返、大幅跳变、再次触发和减弱动态效果。加 `--allow-cursor-changes` 后还会给全帧引擎传入模拟位移，在真实指针位置检查窗口和内容大小、UU 让位及恢复。该步骤不会移动鼠标。

实机检查时，启用完整全帧，快速往返晃动鼠标或在触控板上来回滑动。检查猫猫放大至原来的 3 倍、停止后缩回、点击位置不偏移。单向快移和拖拽应保持原大小。关闭系统的“摇动鼠标指针以定位”后重复检查，应不再放大。

### 2.1.2 原生与全帧的 UU 让位

先运行 `bash Scripts/build.sh`。下面的测试链接正式工作进程，用计数替身替换两个光标后端和用户存储。第一条模拟连接信号，覆盖启用拦截、中途还原、重连、手动暂停、补刷抑制、试用中断和恢复失败。第二条仅在 Mac 确有 UU 被控信号时运行，使用正式检测器。两者都不会连接 UU 或修改指针。

```sh
python3 -B Tests/test_remote_worker.py
python3 -B Tests/test_remote_worker.py --observe-live-uu
```

下方 ControlProbe 的默认测试另外覆盖识别过滤、短暂断线、读取异常与 5 秒后的二次确认。真实端到端验收还需要在被控 Mac 和主控端分别观察指针。已确认原生模式后从电脑连入，核对菜单栏、输入文字、复制粘贴、切换窗口、点击和拖动。再换手机、切回电脑、断开，检查没有中途抢回、双指针和错误自动恢复。对完整全帧重复。主动暂停或还原后，断开不能自行开启。

### 2.1.1 弹窗与远控回归

先运行 `bash Scripts/build.sh`，再在项目根目录构建测试程序。默认只跑筛选测试。最后一条需要先退出 CatCursor，在本机桌面短暂切换光标并显示一个不接收鼠标的测试窗。

```sh
probe=build/ControlProbe.app/Contents
mkdir -p "$probe/MacOS"
test -e "$probe/Resources" || ln -s "$PWD/Resources" "$probe/Resources"
clang -fobjc-arc -O1 -I Sources -Wall -Wextra Tests/test_control_yield.m \
  build/"$(uname -m)"/CCSkinEngine.o build/"$(uname -m)"/CCStorage.o \
  -framework Cocoa -framework IOKit -framework QuartzCore -framework Carbon \
  -framework ImageIO -framework Security -framework ApplicationServices -lproc \
  -o "$probe/MacOS/ControlProbe"
"$probe/MacOS/ControlProbe"
"$probe/MacOS/ControlProbe" --allow-cursor-changes
```

交叉切换检查需要前文的 `build/cursor_surface_probe`。在同一个工作进程中连续两次执行全帧、暂停、继续、稳定原生、恢复。每次切换后由独立进程查旧窗口编号，核对原生槽位及恢复前后的像素与几何信息。检查在工作进程退出前完成，防止退出时的自动清理掩盖残影。

```sh
python3 Tests/test_backend_switch.py --allow-cursor-changes
python3 Tests/test_skin_performance.py --allow-cursor-changes
```

性能检查报告的是工作进程的单核占用和应用生成的帧数。它不能代替移动时的屏幕跟随延迟测量。

测试在真实 WindowServer 上用降低测试面板层级的方式制造完全遮挡，UU 活动和 Skydive 来源均由夹具传入。还需分别使用电脑和手机通过 UU 连接同一台 Mac，检查移动、点击、拖动和断开恢复。再在 UU 连接期间让 Skydive 执行鼠标操作，分别结束两方，核对菜单栏让位提示和手动暂停状态。测试窗无法代替受保护的系统授权框。
