# Testing · 验证范围（2.1.5）

## 自动化与本机验证命令

```sh
# 1. 通用架构构建、脱敏门禁、素材自检与 C 安全事务（UBSan）
bash Scripts/build.sh

# 2. 离线资产包完整性与 C 安全测试（8,394 场景 + 1,451 包检查 + --self-test）
bash Scripts/test.sh

# 3. 打包 Universal / AppleSilicon / Intel 三版 DMG 及 .sha256
python3 Tools/package_variants.py

# 4. 开源脱敏全面审计（源码、App 与三版 DMG 挂载内容）
python3 Tools/privacy_audit.py --app dist/CatCursor.app \
  --dmg dist/CatCursor-2.1.5-Universal.dmg \
  --dmg dist/CatCursor-2.1.5-AppleSilicon.dmg \
  --dmg dist/CatCursor-2.1.5-Intel.dmg
```

专项回归与无扰屏基准验证：

```sh
# 5. Worker 远程交接、素材转换与注册契约测试
python3 -B Tests/test_remote_worker.py
python3 -B Tests/test_converter.py
python3 -B Tests/test_registration_contract.py

# 6. 2.1.5 系统全帧 30 fps（原位直写 + 私有回退 + 故障对抗）离线回归（27 项，零改真实光标）
SDK="$(xcrun --sdk macosx --show-sdk-path)"
clang -isysroot "$SDK" -fobjc-arc -Wall -Wextra -Werror -O2 -I Sources \
  Tests/test_control_yield.m build/arm64/CCSkinEngine.o build/arm64/CCNativeEngine.o \
  build/arm64/CCStorage.o build/arm64/CCSafety.o \
  -framework Cocoa -framework Carbon -framework ImageIO -framework IOKit -framework Security -lproc \
  -o build/test_control_yield
./build/test_control_yield

# 7. CCApp 并发选角、安全输入首启阻塞与休眠恢复失败回归（5 项，纯内存桩零触碰偏好与登录项）
clang -isysroot "$SDK" -fobjc-arc -Wall -Wextra -Werror -O2 -I Sources \
  Tests/test_app_selection.m build/arm64/CCApp.o build/arm64/CCStorage.o \
  -framework Cocoa -framework Carbon -framework ImageIO -framework Security \
  -o build/test_app_selection
./build/test_app_selection

# 8. 无扰屏 206 帧实主题 30 fps 与空闲功耗基准（SetsCursorInBackground=NO）
clang -isysroot "$SDK" -fobjc-arc -Wall -Wextra -Werror -O2 -I Sources \
  Sources/CCSkinEngine.m Sources/CCNativeEngine.m Sources/CCRemoteActivity.m \
  Sources/CCStorage.m Sources/CCSafety.c Tests/test_skin_benchmark.m \
  -framework Cocoa -framework Carbon -framework CoreGraphics -framework ImageIO \
  -framework QuartzCore -framework IOKit -framework Security -lproc \
  -o build/test_skin_benchmark
./build/test_skin_benchmark Resources/Theme
```

## 验证覆盖矩阵

| 验证项 | 说明 |
| :-- | :-- |
| Apple Silicon / macOS 27.0.1 系统全帧 30 fps 原位直写引擎 | 实机实屏验收通过：17 角色原子首帧底座、活跃系统槽位原位 30 fps 直写、高速扫字零频闪不定格、Skydive 录屏/拖动流畅度、控制中心/蓝牙、触控 ID 无盲点与原子还原 |
| Apple Silicon / macOS 27.0.1 轻量 24 帧原生注册与独立回读 | 实机验证 `Arrow / ArrowS / IBeam / cursor.*` 注册、消费者同步与像素级还原 |
| 离线安全与回归全集 | `test_safety`（8,394 场景）、`validate_package`（1,451 项）、`test_control_yield`（27 项）、`test_app_selection`（5 项）、`test_remote_worker`（3 项）、`test_converter`（15 项）、`test_registration_contract`（3 项） |
| 第三方远控（UU 远程）与系统重启/物理休眠 | UU 交接与休眠恢复失败停用自动重启已通过 `test_remote_worker.py`、`test_app_selection` 与离线夹具覆盖；真实跨设备远控与长时休眠需在目标设备实屏复核 |
| Intel 真机与旧 macOS 版本 | 仅具备构建目标（Intel 10.15 / Apple Silicon 11.0）及架构/签名校验，尚未在 Intel 真机或旧系统实跑 |

### 2.1.5 系统全帧 30 fps 回归要点

`Tests/test_control_yield.m`、`Tests/test_app_selection.m` 与 `Tests/test_remote_worker.py` 在不修改真实系统光标、偏好与登录项的前提下，完整覆盖以下路径：

- **活跃槽原位 30 fps 直写与 SkyLight 契约**：离线桩忠实按 `backgroundEnabled` 与 `instantly` 门控，覆盖静止逐帧推进、125 Hz 扫字 0 首帧回闪、固定猫 4 槽仅末槽 `instantly=YES`（单拍 `seed +1`）、相邻同像素帧免写跳过、同像素去重（`outSeed == before`）与 `bg=0` 同步静默丢弃对照。
- **写入窗口切槽与 `postWriteVerifyAt`**：按真实 `pollMilliseconds` 驱动验证首次冷启动、解除固定首拍、多槽写至中途及同像素去重后前台切换 `IBeamS` 均立即中止过期重绘并切入 `text`。
- **静止防死斗与自检测防护**：覆盖同步写入期抢夺、抢夺间插入 3 ms 无变化唤醒空 tick 均 3 帧内退避；同时覆盖 125 Hz 扫字/拖动、30 Hz 异相自定义网页 CSS 光标、1 帧静态角色与固定猫 0 误退避，及 `kCGInterpolationMedium` / `ownFrameRoles` 防回跳与离场 2 秒回访第 73 帧顺滑续播至第 74 帧。
- **三态槽位核验、原子回滚与安全输入延后确认**：验证 `1004 / 1001 / 1011 / (0,0)` 与未实现错误均按 `Unknown` 保留原备份（仅 `1007` 确认缺槽）；验证固定角色底座部分写失败原子回滚；验证 Secure Input 250 ms 安静轮询、0 写槽、延后激活等 `bg=1` 与首帧真实落地再放开确认（`bg` 失败/持续静默丢弃/外部换图 `seed+1` 均回滚报错）及单调 `seq` 隔离旧激活回执与更新的 `select-role` 请求。
- **真机 `--allow-cursor-changes` 可选集成检查**：退出常驻 CatCursor 后执行 `./build/test_control_yield --allow-cursor-changes`，在真实 WindowServer 上验证端到端启用、推帧、UU 模拟让位/恢复与零残留清理。

### 2.1.2–2.1.4 历史验证命令（保留对照）

```sh
python3 -B Tests/test_remote_worker.py
python3 -B Tests/test_remote_worker.py --observe-live-uu
```

历史说明：`Tests/test_backend_switch.py`、`Tests/test_skin_live.py`、`Tests/test_skin_performance.py` 为 2.1.1–2.1.4 浮窗时期留存的实屏脚本；2.1.5 已移除浮窗与 `CGDisplayHideCursor`，优先使用上文 2.1.5 自动化回归与 `Tests/test_skin_benchmark.m`。
