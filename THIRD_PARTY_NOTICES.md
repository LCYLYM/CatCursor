# 素材、作者与第三方说明

## 原素材：[happycatdogt](https://b23.tv/9GbiRGo)

用户提供《普通的鼠标指针 V1.5（修复版）》Windows ZIP、Linux ZIP，以及《公主の话.txt》。Windows 和 Linux 原包原样放在 Originals，原说明也完整保留。

作者说明素材免费发布，供免费学习交流，传播须声明作者，并指向 Bilibili 作者 HappyCadogt。原说明未提供可将其重新授权为 MIT/Apache 或允许售卖的文本。本交付不扩大解释原作者许可。请勿出售素材、隐去原作者署名或宣称拥有其版权。本项目按原作者说明免费传播并署名。商业使用、品牌用途或超出原说明范围的改作，请另向原作者确认。

本项目的应用图标和 README 预览也使用原作者的原始指针画面，因此属于相同素材限制，不属于新增代码 MIT 许可的范围。

原文还感谢 [Linux 适配](https://blog.ryanyuan.top/2026/02/10/cat-cursors/)。此地址是用户提供说明中的来源信息；本包不冒充该适配的作者。Linux ZIP 保持原字节与内部文件，不静默重写其现有说明。

## 新增程序代码

Sources、Scripts、Tools、Tests、工程与构建配置中的新增代码采用 LICENSE-CODE.txt 所列 MIT 条款，仅限这些新增代码，不包括图像、原压缩包、作者原说明或 Apple SDK。

## 研究项目

使用公开 Mousecape / MaCursor 项目的资料核对原生 API ABI、槽位与动画限制；程序是本次新写的实现，不内置其可执行文件、动态库或整份实现源文件。相关一手资料列在 Docs/研究与边界.md。API 互操作声明和功能行为的研究不构成对这些项目名称或商标的所有权主张。

## Apple 与工具链

Apple 框架在运行/构建时由用户的 macOS 提供；Apple SDK、Xcode、系统字体、签名证书和私钥不包含在交付包。无需且不得为了本工具去关闭系统完整性保护。

## 可选维护依赖

Pillow 只用于重新转换和测试素材，遵循其自身许可；本包未内置 Pillow。最终应用的构建与运行不依赖 Python 或 Pillow，也不会通过脚本联网安装它们。

## macOS adaptation

改装by [生鱼安乐](https://github.com/LCYLYM)。本项目负责 macOS 应用与运行适配，原指针形象与动画由 [happycatdogt](https://b23.tv/9GbiRGo) 创作。
