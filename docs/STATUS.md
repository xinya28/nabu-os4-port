# 状态清单（诚实版）

最后更新：2026-11-29

这张表回答一个问题：**哪些是"已经验证过"，哪些只是"代码写完了"。**
没有中间态——"看起来能跑"不算验证。

> 2026-11-29 更新：ROM 段已经在真实 OS4 OTA 上跑到 `06 package`。
> `00`–`06` 全绿（`build-rom` run #6，commit `7f8da89`），`07 verify` 只剩一项红：
> `vndk-33` 缺失——这一项要 nabu 原厂 `system.img` 里的 VNDK 库，仓库和 CI 里都没有。

## 1. 流水线各段

| 段 | 状态 | 证据 / 说明 |
| --- | --- | --- |
| 00 preflight | ✅ 已在 CI 实跑 | `build-rom` run #3 / #5 / #6 均通过（含 `--install` 装 payload-dumper-go 2.1.0） |
| 01 fetch | ✅ 已在 CI 实跑 | 同一个 uke OTA 三次实跑：run #3 用时 1h43m、run #5 4m17s、run #6 1h21m（速率取决于 CDN 侧），sha256 `a881da41…121802c8` 每次都校验通过 |
| 02 unpack | ✅ **修复后已实跑通过** | run #5 / #6：OTA 的 `payload.bin` 被正确识别（不再误走"整包解压 8.6 GB"分支），解出 system 933 MiB / product 5.6 GiB / system_ext 809 MiB 三个 erofs 分区，索引落在 `work/images/index.json` |
| 03 debloat | ⚠️ 实跑过，但精简实际没生效 | run #7（`minimal`）第一次真跑这一档：解包/重打包都正常，可是 `pkgscan` 报 `0 packages, 62 unparsed`——AXML 解析器有六处二进制布局写错，真实 APK 一个包名都解不出来，于是 `matchpkg 命中 0/34`，**实际什么都没删**。解析器已修（`tools/axml_fixture.py` + selftest 用例覆盖），但**还没在真实固件上复跑**，`packages.txt` 仍未校准 |
| 04 port | ⚠️ 已实跑，有 1 个阻塞问题 | run #6：属性注入（`system/build.prop` 与 `build.prop` 各 appended=14）、tablet 形态校验、file_contexts 收集（763 / 772 / 1033 条规则）都生效；阻塞项是 `vndk-33` 缺失，见第 2 节 |
| 05 kernel | ✅ **CI 全绿 + 已在真机验证** | 2026-11-27 `build-kernel` run #5（`d5e1616`）全绿：`Image` 45 MB、`ARMd` magic 正确、AnyKernel3 zip 22 MB 已上传为 artifact #15198900145；vermagic = `4.14.180-perf-perf SMP preempt mod_unload modversions aarch64`，`CONFIG_MODVERSIONS=y / MODULE_UNLOAD=y / KPROBES=y / KSU=y`。更早的同一套补丁/配置曾在真机 `fastboot boot` 验证（KERNEL.md 第 5 节） |
| 06 package | ✅ 已实跑 | run #6：system 915 MiB、system_ext 794 MiB 原样入包，product 5.5 GiB 按 1800 MiB 切成 4 段；`MANIFEST.json` 与重建后的 `SHA256SUMS` 自校验通过 |
| 07 verify | ⚠️ 已实跑，1 项红 | run #6：`SHA256SUMS` 全部匹配、`system.img`/`system_ext.img` erofs 可解析、`MANIFEST.json` 结构完整；唯一失败项是 04 报出的 vndk-33 阻塞问题 |
| lint / selftest | ✅ **CI 已通过** | lint run #15 / #17 / #18（`b05f054` / `7f8da89` / `7d76bd0`）全绿：shellcheck 0 告警、python 语法、`selftest.sh`（含 mkfs.erofs→detect_fs→dump.erofs 往返）、TOML 解析、workflow YAML 解析 |

## 2. 关键结论

| 结论 | 状态 | 依据 |
| --- | --- | --- |
| 内核必须 4.14.180 + modversions | ✅ 成立 | vendor 模块 vermagic + 符号 CRC；升 4.19 会全部加载失败 |
| 熄屏挂起需要屏幕状态门控 | ✅ 成立 | 真机：亮屏 3′20″ 内 0 次挂起；熄屏 deep suspend `success=14` |
| OS4 只能以 hybrid 形态移植 | ✅ 成立（架构层面） | vendor/HAL 与 SoC 绑定；整包搬必然不起 |
| OS4 的 system 与 nabu 的 vendor 之间差一个 VNDK，必须注入 | ✅ 成立（已在真实固件上触发） | run #6：`ro.vndk.version=33` 是对齐 nabu（Android 13）故意注入的，而 OS4 的 system 只带自己的 vndk 目录，镜像里没有 `lib64/vndk-33`；04 因此报阻塞项，07 据此判红。缺的库只能从 nabu 原厂 system 里取 |
| erofs 重打包能保留 SELinux 标签与压缩 | ✅ 成立 | run #6：`mkfs.erofs` 带 `+ contexts`（763 / 772 / 1033 条规则）和 `-zlz4hc,10`，尺寸与原镜像基本持平（933→915 MiB、809→794 MiB），不再膨胀 |
| 精简档位在真实固件上"跑通"不等于"删掉了东西" | ✅ 成立（已踩到） | run #7：03 的退出码是 0、日志也写着"重打包完成"，但 `pkgscan` 一个包名都没解析出来，删除集合是空的。**只看退出码会误判成功**，必须核对 `debloat-report.txt` 的命中数 |
| OS4 的 system 能在 nabu 的 vendor 上跑起来 | ❌ **未验证** | 取决于 HIDL/AIDL 与 sepolicy，见 PORTING.md 第 3 节 |
| 精简后的镜像能开机 | ❌ **未验证** | 需要真机；删错包只能靠回归发现 |
| 触控笔侧键能上报 | ❌ **未实现** | 帧内字节定位未完成，见 KERNEL.md 第 4 节 |

## 3. 明确没做的事

- 只用了一份真实固件（`uke` 的 OS4.0.4.0.XOZCNXM OTA），没有试过其它机型/版本；
- 没有在 nabu 上刷过 OS4 的任何一份 system 镜像；
- 没有做 vendor sepolicy 合并、没有做相机/蜂窝适配；
- 没有处理 OS4 的 `super` 布局（只按逻辑分区刷写，不重建 super）；
- ROM 段已有 CI 实跑记录（`build-rom` run #4 / #5 / #6），但**没跑过精简档位**：
  `none` 之外的三档都还没在真实固件上执行过。

### 已经由 CI 证明的"脚本本身能跑"

内核段从 clone 上游 → 打两个 autosleep 补丁 → 追加 Makefile → 合并配置片段 →
下载 LLVM 20.1.8 → 编译（首轮 `-Werror=unused-but-set-variable` 失败后按设计用
`KCFLAGS` 重试成功）→ 从 `Image.gz-dtb` 解出裸 `Image` → AnyKernel3 打包 → 上传，
每一步都在这条流水线里真的执行过。这一段的脚本错误已经清掉了。

ROM 段现在也跑过真实镜像了（`build-rom` run #6）：9 GB OTA 下载并校验 sha256 →
识别 `payload.bin` 并只解指定的三个分区 → 透传 → 解包/注入属性/收集 file_contexts →
按原镜像的压缩和块大小重打包 → 切分打包 → 自检。**除 `07` 的 vndk 一项外全绿。**
一路修掉的真实 bug（都只在真实固件上才暴露）：

1. `02 unpack`：`unzip -l | grep` 无命中在 `set -e` 下静默终止（run #3）；
2. `02 unpack`：`grep -q` 命中即退导致 `unzip` 吃 SIGPIPE，被误判成"没有 payload.bin"；
3. `lib.sh extract_image`：解包用 root、收尾按普通用户 `rm -rf`，属主没还回来就删不掉（run #4）；
4. `image_lib harvest_contexts`：`find` 缺 `-print0`，与 `read -d ''` 不匹配 → 永远收集到 0 个
   file_contexts，重打包出来的镜像没有 SELinux 标签（run #4 / #5）；
5. `image_lib erofs_original_params`：压缩判定靠 `dump.erofs` 文案，从未命中 →
   全都不压缩重打包，product 从 5.6 GiB 涨到 6.9 GiB（run #5）；
6. `image_lib mkfs.erofs --mount-point`：一律写 `/`，product/system_ext 的规则匹配不上；
7. `tools/pkgscan.py`：AXML 解析六处布局写错（chunk 头、字符串池偏移、START_ELEMENT
   的 attrExt、属性项、UTF-16 池长度域、返回值不是元组），真实 APK 全部 unparsed ——
   03 因此静默不删任何东西（run #7）。

## 4. 下一步该按什么顺序做

1. **补上 vndk-33，让 `07` 转绿**：把 nabu 原厂 `system.img` 放到能被 CI 下载的地方
   （Release 直链即可），用 `vndk_image_url` 输入再跑一次 `build-rom`；`04` 会从里面抽
   `lib64|lib/vndk-*` 注入，`07` 的阻塞项随之消失；
2. **复跑 `profile=minimal`**，验证 `pkgscan` 修复后真的能解析出包名（看日志里的
   `pkgscan: N packages` 与 `matchpkg: 命中 M / 待删 34`），再对着 `debloat-report.txt`
   的命中/未命中清单校准 `packages.txt`；
3. 才开始试刷 system 侧，并按 PORTING.md 第 5 节分阶段验证；
4. 每解决一个子系统，回填第 2 节的状态（带日志/截图依据）。

> 顺序的意义：每一步只引入一个变量。跳过前面直接刷移植包，出问题时无法判断
> 是"脚本写错"还是"移植本身不通"。
