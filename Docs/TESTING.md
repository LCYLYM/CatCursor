# Testing · 验证范围

## macOS 26.5.2 / Apple Silicon

The 1.2.0 application was installed and used on a physical Mac. The following behavior was observed during development:

- 43 live checks covering skin modes, sizes, cursor roles and restoration.
- Confirmed preferences survive process restarts; both worker and application crash recovery resume the confirmed skin.
- Restore and explicit quit disable automatic application. Closing the window keeps the skin active.
- The five-step guide completes through actual trial and confirmation actions.
- The user confirmed that pointer dragging felt responsive after the window-submission fix. This is qualitative feedback, not a measured latency figure.

1.2.0 已在 Apple Silicon / macOS 26.5.2 安装使用。开发期间完成 43 项真实皮肤与恢复检查、自启服务注册、主进程及工作进程异常恢复、主动恢复和退出、新手引导实际操作。鼠标拖动手感经用户确认；尚无端到端物理延迟测量。

## Reproduce · 复现

```sh
bash Scripts/build.sh
bash Scripts/test.sh
```

The build runs 340 bundled variant-sheet checks and 8,394 C safety assertions. The Python source audit also checks original sheets, archive integrity and hashes.

Live tests temporarily change the pointer. Save work and run them deliberately:

```sh
clang -fobjc-arc -framework Cocoa Tests/cursor_surface_probe.m -o build/cursor_surface_probe
python3 Tests/test_skin_live.py --allow-cursor-changes --section quick
python3 Tests/test_skin_live.py --allow-cursor-changes --section recovery
```

## Device coverage · 设备覆盖

| Surface | Status |
| :-- | :-- |
| Apple Silicon, macOS 26.5.2, installed skin and restore | PASS — observed during development |
| LaunchAgent registration and real process crash recovery | PASS — observed during development |
| Full reboot/login, physical sleep/wake, user switching | BLOCKED — device lifecycle not tested |
| Intel hardware / older macOS | BLOCKED — target devices unavailable |
| Fresh internet download through Gatekeeper | BLOCKED — first-download flow not tested end to end |

Minimum deployment targets (Intel 10.15, Apple Silicon 11.0) describe the binaries, not a promise of working on every matching system. The application uses private cursor APIs, whose behavior can change between macOS versions. The supervisor detects a missing application process; recovery from an application that remains alive but hangs has not been validated.

最低构建版本不代表对应设备已通过运行验收。程序使用私有光标接口，系统升级可能改变其行为。保活检查进程是否存在；持续挂起但未退出的主进程尚未验证恢复。
