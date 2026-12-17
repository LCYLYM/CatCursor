# Testing · 验证范围（2.1.0）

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
  --dmg dist/CatCursor-2.1.0-Universal.dmg \
  --dmg dist/CatCursor-2.1.0-AppleSilicon.dmg \
  --dmg dist/CatCursor-2.1.0-Intel.dmg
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
