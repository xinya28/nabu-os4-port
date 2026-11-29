# 状态清单（诚实版）

最后更新：2026-11-30

这张表回答一个问题：**哪些是"已经验证过"，哪些只是"代码写完了"。**
没有中间态——"看起来能跑"不算验证。

> 2026-11-30 更新：**ROM 段整条链路在真实固件上跑通了**——`build-rom` run #15
> （commit `fa3cdfa`，`profile=minimal`）`00`–`07` 全绿，`07 verify` 五项全过：
> `SHA256SUMS` 匹配、`system.img`(908 MiB)/`system_ext.img`(780 MiB) erofs 可解析、
> 移植层报告无阻塞问题、`MANIFEST.json` 完整。产物 6.5 GB（product 4.9 GiB 切成 3 段）。
> **注意：这只证明"镜像级自检通过"，OS4 能不能在 nabu 上开机仍未验证。**

## 1. 流水线各段

| 段 | 状态 | 证据 / 说明 |
| --- | --- | --- |
| 00 preflight | ✅ 已在 CI 实跑 | `build-rom` run #3 / #5 / #6 / #15 均通过（含 `--install` 装 payload-dumper-go 2.1.0） |
| 01 fetch | ✅ 已在 CI 实跑 | 同一个 uke OTA 多次实跑：1h43m（run #3）、4m17s（run #5）、1h21m（run #6）、4m27s（run #15）——速率完全取决于 CDN 侧；sha256 `a881da41…121802c8` 每次校验通过 |
| 02 unpack | ✅ **修复后已实跑通过** | run #5 / #6 / #8 / #15：OTA 的 `payload.bin` 被正确识别，解出 system 933 MiB / product 5.6 GiB / system_ext 809 MiB 三个 erofs 分区，索引落在 `work/images/index.json` |
| 03 debloat | ✅ **已实跑，精简真实生效** | run #8 首次真正跑通（`pkgscan` 解析 62/153/64 个包，0 失败）；run #15 复核：`matchpkg 命中 5+14+2 = 21`，共回收 **857 MiB**，`packages.txt` 已按真实命中校准（safe 34→21 条，13 条本固件不存在已注释） |
| 04 port | ✅ **已实跑，无阻塞问题** | run #15：属性注入、tablet 形态校验、file_contexts 合并（system 763 / product 772 / system_ext 1033 条规则）生效；`port-report.md` 无 PROBLEM，07 的"移植层报告"项为绿 |
| 05 kernel | ✅ **CI 全绿 + 已在真机验证** | 2026-11-27 `build-kernel` run #5（`d5e1616`）全绿：`Image` 45 MB、`ARMd` magic 正确、AnyKernel3 zip 22 MB 已上传为 artifact #15198900145；vermagic = `4.14.180-perf-perf SMP preempt mod_unload modversions aarch64`，`CONFIG_MODVERSIONS=y / MODULE_UNLOAD=y / KPROBES=y / KSU=y`。更早的同一套补丁/配置曾在真机 `fastboot boot` 验证（KERNEL.md 第 5 节） |
| 06 package | ✅ 已实跑 | run #15：system 908 MiB、system_ext 780 MiB 入包，product 4.9 GiB 按 1800 MiB 切成 3 段，总计 6.5 GB；`MANIFEST.json` + `SHA256SUMS` 自校验通过。未生成 boot.img（`build_kernel=false`，符合预期） |
| 07 verify | ✅ **五项全绿** | run #15：`SHA256SUMS` 全部匹配、`system.img`/`system_ext.img` erofs 可解析、移植层报告无阻塞问题、`MANIFEST.json` 结构完整、无空分区。注意：被切分的 `product.img.part-*` 只受 SHA256SUMS 保护，不做深度校验 |
| lint / selftest | ✅ **CI 已通过** | lint run #29 / #31（`927e681` / `fa3cdfa`）全绿：shellcheck、python 语法、`selftest.sh`（erofs 往返 + 压缩判定 + AXML 解析 + propset + matchpkg）、TOML 解析、workflow YAML 解析 |

## 2. 关键结论

| 结论 | 状态 | 依据 |
| --- | --- | --- |
| 内核必须 4.14.180 + modversions | ✅ 成立 | vendor 模块 vermagic + 符号 CRC；升 4.19 会全部加载失败 |
| 熄屏挂起需要屏幕状态门控 | ✅ 成立 | 真机：亮屏 3′20″ 内 0 次挂起；熄屏 deep suspend `success=14` |
| OS4 只能以 hybrid 形态移植 | ✅ 成立（架构层面） | vendor/HAL 与 SoC 绑定；整包搬必然不起 |
| ~~OS4 与 nabu vendor 之间差一个 VNDK，必须注入~~ **已推翻** | ❌ **前提不成立** | 2026-11-30 用真实 nabu 固件核实：OS1.0.3.0.TKXCNXM 的 system 分区（ext4，1.2 GB）解包后 3129 个文件，**整棵树里没有任何名字带 vndk 的目录**；OS4（uke）的 system 也不再声明 `ro.vndk.version`（propset 14 个 key 全是新增）。两边都不是 GSI 式构建，都不提供版本化 VNDK。原先注入 `ro.vndk.version=33` 并校验 `lib64/vndk-33`，等于检查一个连原厂固件都过不了的条件，已撤掉（`require_vndk_dir=false`，仍告警） |
| erofs 重打包能保留 SELinux 标签与压缩 | ✅ 成立 | run #15：`mkfs.erofs` 带 `+ contexts`（763 / 772 / 1033 条规则）与 `-zlz4hc,10`，system 933→908 MiB、product 5.6→**4.9 GiB**、system_ext 809→780 MiB。压缩判定必须读 superblock 的 `feature_incompat`——用"表观大小 vs 镜像大小"猜会在删包后翻车（run #14 的 product 因此从 5.6 涨到 6.1 GiB） |
| 精简档位在真实固件上"跑通"不等于"删掉了东西" | ✅ 成立（已踩到） | run #7：03 的退出码是 0、日志也写着"重打包完成"，但 `pkgscan` 一个包名都没解析出来，删除集合是空的。**只看退出码会误判成功**，必须核对 `debloat-report.txt` 的命中数 |
| OS4 的 system 能在 nabu 的 vendor 上跑起来 | ❌ **未验证** | 取决于 HIDL/AIDL 与 sepolicy，见 PORTING.md 第 3 节。撤掉 VNDK 校验不等于没风险：vendor 的 A13 HAL 与 OS4 的 A17 库之间没有 VNDK 隔离，ABI 不兼容只能在真机上暴露 |
| 精简后的镜像能开机 | ❌ **未验证** | 需要真机；删错包只能靠回归发现 |
| 触控笔侧键能上报 | ❌ **未实现** | 帧内字节定位未完成，见 KERNEL.md 第 4 节 |

## 3. 明确没做的事

- 只用了一份真实固件（`uke` 的 OS4.0.4.0.XOZCNXM OTA），没有试过其它机型/版本；
- 没有在 nabu 上刷过 OS4 的任何一份 system 镜像；
- 没有做 vendor sepolicy 合并、没有做相机/蜂窝适配；
- 没有处理 OS4 的 `super` 布局（只按逻辑分区刷写，不重建 super）；
- 精简只跑过 `none` 与 `minimal`；`balanced` / `aggressive` 没在真实固件上执行过；
- 没有验证过被切分的 `product.img.part-*` 能拼回可用镜像（只做了 SHA256SUMS 校验）。

### 已经由 CI 证明的"脚本本身能跑"

内核段从 clone 上游 → 打两个 autosleep 补丁 → 追加 Makefile → 合并配置片段 →
下载 LLVM 20.1.8 → 编译（首轮 `-Werror=unused-but-set-variable` 失败后按设计用
`KCFLAGS` 重试成功）→ 从 `Image.gz-dtb` 解出裸 `Image` → AnyKernel3 打包 → 上传，
每一步都在这条流水线里真的执行过。这一段的脚本错误已经清掉了。

ROM 段现在也跑过真实镜像了（`build-rom` run #15，`profile=minimal`）：8.6 GB OTA
下载并校验 sha256 → 识别 `payload.bin` 并只解指定三个分区 → 精简（真删 21 个包、
回收 857 MiB）→ 解包/注入属性/合并 file_contexts → 按原镜像的压缩与块大小重打包 →
切分打包 → 自检。**`00`–`07` 全绿。**
一路修掉的真实 bug（都只在真实固件上才暴露）：

1. `02 unpack`：`unzip -l | grep` 无命中在 `set -e` 下静默终止（run #3）；
2. `02 unpack`：`grep -q` 命中即退导致 `unzip` 吃 SIGPIPE，被误判成"没有 payload.bin"；
3. `lib.sh extract_image`：解包用 root、收尾按普通用户 `rm -rf`，属主没还回来就删不掉（run #4）；
4. `image_lib harvest_contexts`：`find` 缺 `-print0`，与 `read -d ''` 不匹配 → 永远收集到 0 个
   file_contexts，重打包出来的镜像没有 SELinux 标签（run #4 / #5）；
5. `image_lib mkfs.erofs --mount-point`：一律写 `/`，product/system_ext 的规则匹配不上；
6. `image_lib` 压缩判定：先按 `dump.erofs` 文案匹配（从未命中，run #5 全部不压缩），
   改成比表观大小后又因"删包后树变小"翻车（run #14 product 5.6→6.1 GiB），
   最终改成读 superblock 的 `feature_incompat`（run #15 回落 4.9 GiB）；
7. `tools/pkgscan.py`：AXML 解析六处布局写错（chunk 头、字符串池偏移、START_ELEMENT
   的 attrExt、属性项、UTF-16 池长度域、返回值不是元组），真实 APK 全部 unparsed ——
   03 因此静默不删任何东西（run #7）；
8. `selftest.sh` 没 source `image_lib.sh`，新加的压缩判定断言以 `command not found`
   的形式假通过（lint #30）。

## 4. 下一步该按什么顺序做

1. **真机验证（现在唯一的前置条件）**：`fastboot boot out/boot-nabu-os4.img` 先确认内核段，
   再按 `docs/PORTING.md` 第 5 节分阶段刷 system 侧。镜像级自检全绿**不代表能开机**，
   vendor 的 A13 HAL 与 OS4 的 A17 库之间没有 VNDK 隔离，ABI 不兼容只能在这里暴露；
2. 真机出问题就按子系统回填第 2 节（launcher/输入/显示/音频……各自一行）；
3. 想更激进地瘦身再跑 `balanced` / `aggressive`，但每档都要真机回归；
4. 触控笔侧键上报（未实现），见 `docs/KERNEL.md` 第 4 节。

> 顺序的意义：每一步只引入一个变量。跳过真机直接发布产物，出问题时无法判断
> 是"脚本写错"还是"移植本身不通"。
