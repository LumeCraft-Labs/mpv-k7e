# vf=k7e 补丁

`0001-vf-k7e-integration.patch` 是 `vf=k7e` 的集成补丁。默认应用于
[`mpv-source.env`](../mpv-source.env) 固定的上游 commit，也支持对构建时
解析到的最新稳定 release tag 或最新 commit 尝试应用。

补丁包含：

- `DOCS/man/vf.rst`
- `filters/user_filters.c`
- `filters/user_filters.h`
- `meson.build`
- `meson.options`

`source/video/filter/vf_k7e.c` 是独立维护的桥接层源码。应用脚本会先应用
集成补丁，再将该文件复制到拉取的 mpv 源码树中。

脚本会先用 `git apply --check` 检查完整补丁。若所选上游源码与补丁产生
冲突，构建立即中止，不会应用部分修改。

集成过程保留以下三个逻辑 commit：

1. `936c8b4c47b0a2ee03694d3d40683022c977fd44` — DML/CUDA
2. `887b1208b075f114c85b2c960350c500a11a326a` — TensorRT
3. `03e47ca9e4680ffe1e9c442a65b95ef95b31b6fd` — DOVI 警告
