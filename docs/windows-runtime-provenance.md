# Windows 运行时来源复核

核对对象：候选分支当前锁定的 7 个 Windows x64 DLL（与 149 包核对相同）。本页只记录证据与缺项，不代表正式发布已获许可或签名。

## libmpv：找到构建过程，未找到完整的对应源码快照

- [20261204 上游发布](https://github.com/shinchiro/mpv-winbuild-cmake/releases/tag/20261204) 对应 [构建配方 75033c1e5b20](https://github.com/shinchiro/mpv-winbuild-cmake/tree/75033c1e5b207aee88d0c44a5839331ba64dfb5d)。使用的 DLL 为标准 x86_64，不是 x86_64_v3，也不是 ARM64。
- 已确认 mpv 为 `97f1d50712d2`、FFmpeg 为 `2c28a8c9aae2`。后者既见于同一发布的 FFmpeg 文件名，也能从实际 DLL 的版本字符串读出。精确上游和散列见[随包声明](../THIRD_PARTY_NOTICES.md)。
- [标准 x86_64 job](https://github.com/shinchiro/mpv-winbuild-cmake/actions/runs/47232390722/job/144702648879) 成功，发布上传也成功；整个 upstream run 的失败项是另一个 Gist 日志步骤。公开 job 日志显示恢复 `src_packages` 缓存并更新依赖，例如 libplacebo；并未归档所有依赖提交。FFmpeg、mpv 和 libplacebo 的配方不是全依赖锁文件。
- [工作流本身](https://github.com/shinchiro/mpv-winbuild-cmake/blob/75033c1e5b207aee88d0c44a5839331ba64dfb5d/.github/workflows/mpv_clang.yml) 把详细构建日志作为仅保留一天的产物，把源码目录存入 Actions 缓存。核对公开 artifact 清单时只有普通和 Debug 二进制包，没有可分发的源码快照。GitHub 的自动打包源码下载只覆盖配方仓库，不等于对应完整源码。

## ANGLE：把二进制自报、源码依赖和未证实项分开

| 文件 | 实物证据 | 来源与剩余核对 |
| --- | --- | --- |
| `libEGL.dll`、`libGLESv2.dll` | PE 版本资源都写明 ANGLE **2.1.18844 · 2693b03eba82** | [对应源码](https://github.com/google/angle/tree/2693b03eba82a424a19febaacaab4115a45b7682)；随包加入该提交的 BSD 许可原文。 |
| `zlib.dll` | 版本字符串 **1.2.12** | 同一 ANGLE 提交的 [DEPS](https://github.com/google/angle/blob/2693b03eba82a424a19febaacaab4115a45b7682/DEPS) 锁到 Chromium [zlib 64bbf988](https://chromium.googlesource.com/chromium/src/third_party/zlib/+/64bbf988543996eb8df9a86877b32917187eba8f/)，其许可文件也标明 1.2.12，已随包保留。独立 DLL 没有证实精确源提交。 |
| `vk_swiftshader.dll` | PE 版本 **5.0.0**，无可确认源码提交 | ANGLE DEPS 指向 [SwiftShader ee0d0b41](https://github.com/google/swiftshader/tree/ee0d0b41a62640e0c37d1611f84e7533072c7256)，有 [Apache 许可原文](https://github.com/google/swiftshader/blob/ee0d0b41a62640e0c37d1611f84e7533072c7256/LICENSE.txt)。这是复现线索，不能代替原归档的逐文件构建记录。 |
| `vulkan-1.dll` | PE 版本 **1.0.1111.2222.Dev Build**，不足以识别提交 | ANGLE 的 [vulkan-deps 锁文件](https://chromium.googlesource.com/vulkan-deps/+/00594ab942b503de4abfb817394bf5970256d2e3/DEPS) 指向 [Vulkan-Loader c3601d4d](https://github.com/KhronosGroup/Vulkan-Loader/tree/c3601d4d914212a22e0ebed5329847b9ce89596f)。尚未证实独立 DLL 由该提交构建。 |
| `d3dcompiler_47.dll` | PE 版本 **10.0.20348.1**，发布包 SHA-256 与原 ANGLE 归档一致 | [Microsoft 文档](https://learn.microsoft.com/en-us/windows/win32/directx-sdk--august-2009-)明确 SDK 提供可再分发的 DLL；[SDK 归档](https://learn.microsoft.com/windows/apps/windows-sdk/downloads-archive)列有 10.0.20348.0。仍需和官方 SDK 的 x64 Redist 实物比 SHA-256，并保存适用条款；版本相近不是匹配证据。 |

## 关闭发布缺项的路径

1. 如能获得上游构建时的完整源码快照、补丁与依赖清单，核对它们是否覆盖实际 DLL，并和对应二进制一起提供。
2. 若拿不到快照，用相同 mpv/FFmpeg 主版本建立可追溯的自有构建，锁定全部源码、子模块和构建输入，构建时保留锁清单、补丁、许可证及哈希。目标是让**新发出的** DLL 有完整对应材料，不把重跑上游配置得到的新 DLL 误认为 149 的原文件。并行评估用来源明确的 ANGLE 构建与官方 SDK Redist 替换旧归档；不更换 Flutter 或 mpv。
3. 更换任何 DLL 后，新建验证包，先测 D3D11/HDR 和兼容渲染路径，再做安装和覆盖升级；更新 DLL 校验清单。未完成前不出正式安装包。

## 现有版本与后续发包

mpv 官网把 shinchiro 列为第三方 Windows 构建，不是 mpv 官方二进制；这个链接能证明分发来源，不能提供对应源码。完整对应源码仍无可核验的公开快照；不能把当前 HEAD、仅 mpv/FFmpeg 的源码或 GitHub 自动打包的配方冒充实际二进制的对应源码。

当前项目代码在权利人确认后采用 [GPL-3.0-only](../LICENSE)；随包的 MIT/BSD/GPL 文本仍描述相应依赖。这不等于已补齐所分发二进制的第三方许可、通知或对应源码，也不改变历史版本的发布记录。已发布的 v1.0.0–v1.0.2 不自动撤回或重打标签；新增门禁不是对旧资产的补救或认可。

实物可追溯后的候选应记录候选 DLL 校验值、各源归档及哈希、 patches/子模块、工具链和构建安装脚本，并实际从该组材料完成构建。用新 DLL 走完图像、音频、安装回归后，依旧应为旧发行保留或补充其**原有二进制**所需的材料；新 DLL 的源码不能用于证明历史二进制符合要求。
