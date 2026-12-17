# 素材、作者与第三方说明

## 原素材：[happycatdogt](https://b23.tv/9GbiRGo)

本仓库包含《普通的鼠标指针 V1.7》的 Windows 原始素材压缩包（`Originals/Windows-V1.7-original.zip`）与原作者说明（`Originals/公主の话.txt`），未混入作者压缩包中的第三方打包程序二进制。

原作者声明素材免费发布，供学习交流与二创使用，传播须声明作者，不可用于商业或违法用途。本仓库不扩大解释原作者许可：请勿出售素材、隐去原作者署名或宣称拥有素材版权。应用图标与 README 预览均基于原作者素材制作，同样受原作者说明约束，不适用代码 MIT 许可。

## 新增程序代码

`Sources`、`Scripts`、`Tools`、`Tests`、工程与构建配置中的新增代码采用 `LICENSE-CODE.txt` 所列 MIT 许可，仅覆盖这些新增代码，不覆盖任何图像、原始素材包或作者说明。

## 研究参考

原生光标注册与恢复机制参考了公开开源社区对 macOS CoreGraphics / SkyLight 光标接口的互操作研究资料（见 `Docs/研究与边界.md`）。本仓库代码为独立编写，不包含任何第三方闭源程序或动态库。

## Apple 与维护工具

运行与普通构建仅依赖用户本机 macOS 系统与 Apple Command Line Tools。重新转换素材与生成预览图时需要可选的 Python Pillow 库，最终打包应用不依赖 Python。

## macOS 适配

改装 by [生鱼安乐](https://github.com/LCYLYM)。
