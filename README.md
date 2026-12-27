# mpv-k7e

mpv `vf=k7e` 桥接层的构建仓库。

本仓库维护桥接源码、上游集成补丁和可复现的 Windows 构建脚本。mpv
默认根据 [`mpv-source.env`](./mpv-source.env) 中记录的精确 commit
检出，也可以在构建时选择最新稳定 release tag 或最新 commit。K7sEngine
的源码与构建由
[`K7sEngine`](https://github.com/LumeCraft-Labs/K7sEngine)
独立维护；运行时由桥接层动态加载 `K7sEngine.dll`，编译 mpv 时不需要
K7sEngine 的头文件、导入库或 DLL。

## 仓库内容

`vf=k7e` 的集成内容分为：

- [`source/video/filter/vf_k7e.c`](./source/video/filter/vf_k7e.c)：
  桥接层的独立源码
- [`patches/0001-vf-k7e-integration.patch`](./patches/0001-vf-k7e-integration.patch)：
  文档、滤镜注册和 Meson 集成补丁
- [`mpv-source.env`](./mpv-source.env)：固定的 mpv 上游基线和集成元数据

构建 mpv 时不会拉取或链接 K7sEngine 源码。

## 环境要求

- Windows x64
- Git
- PowerShell
- Meson 和 Ninja
- 完整的 mpv 编译工具链及本地依赖

请在 PowerShell 中运行脚本。支持已安装 mpv 依赖的 MSYS2 UCRT64 或
Clang64 环境。脚本默认自动选择本机已安装的 MSYS2 UCRT64 工具链；若要使用
当前命令行环境中已配置的编译器，请传入 `-Toolchain environment`。

## 构建

```powershell
.\scripts\build.ps1
```

脚本会：

1. 解析并拉取选定的 mpv commit 到被忽略的 `build` 目录；
2. 在应用补丁前拒绝含有未提交修改的源码目录；
3. 应用集成补丁并复制桥接源码；
4. 强制启用 [`meson-options.txt`](./meson-options.txt) 中列出的
   Windows、运行时和渲染功能；
5. 编译 mpv。

上游源码模式由 `-Upstream` 控制：

```powershell
# 默认：使用 mpv-source.env 中固定的 commit
.\scripts\build.ps1
.\scripts\build.ps1 -Upstream pinned

# 使用当前最新的稳定 vX.Y.Z release tag
.\scripts\build.ps1 -Upstream latest-release

# 使用远端 HEAD 指向的最新 commit
.\scripts\build.ps1 -Upstream latest-commit
```

动态模式只用于解析来源，解析完成后仍以得到的精确 commit 拉取和构建。
目录名中会包含来源模式和 commit 短哈希。若集成补丁与所选源码产生
冲突，脚本会在应用任何补丁前中止构建，不会保留半应用结果。

当前构建明确要求 `k7e`、`d3d11`、`lcms2`、`luajit`、`shaderc`、
`spirv-cross`、`wasapi` 和 `zimg`，并启用 libmpv。此 mpv 基线同时将
`libass` 和 `libplacebo` 作为必须的核心依赖。

默认通过 `http://127.0.0.1:7890` 代理拉取源码。可以指定其他代理；在不需要
代理的环境中也可以传入空值：

```powershell
.\scripts\build.ps1 -Proxy "http://localhost:3128"
.\scripts\build.ps1 -Proxy ""
```

也可以分别执行拉取、应用和编译步骤：

```powershell
.\scripts\fetch-mpv.ps1 -Destination .\build\mpv
.\scripts\fetch-mpv.ps1 -Upstream latest-release `
    -Destination .\build\mpv-latest-release
.\scripts\apply-k7e.ps1 -MpvSource .\build\mpv
.\scripts\build.ps1 -MpvSource .\build\mpv -BuildDirectory .\build\meson
```

## 打包

本仓库只生成 mpv 发行包。打包脚本会复制 `mpv.exe`、`mpv.com`、
`libmpv-2.dll`，递归收集它们依赖的 MSYS2 运行时 DLL，并加入构建信息、
许可证与依赖清单。

```powershell
.\scripts\package.ps1
.\scripts\package.ps1 -Upstream latest-release
.\scripts\package.ps1 -Upstream latest-commit
```

最终生成 `dist\*.7z` 和对应的 `.sha256` 文件。脚本会在隔离 `PATH` 中启动
打包后的 mpv、确认 `vf=k7e` 已注册并检查压缩包完整性。

K7sEngine 不由本仓库分发；`K7sEngine.dll`、ONNX Runtime、CUDA 和 TensorRT
不会进入 mpv 发行包。

## 仓库约定

- 拉取的源码、构建产物、本地依赖前缀和发行压缩包均被 Git 忽略。
- 所有受版本控制的文本文件使用 UTF-8 和 LF 换行。
- 桥接源码和集成补丁固定并带有校验值。
- 上游源码模式默认为固定 commit；动态解析后仍锁定为精确 commit。
- 脚本会校验解析后的 mpv commit 和集成源码。

项目许可证见 [LICENSE](./LICENSE)。
