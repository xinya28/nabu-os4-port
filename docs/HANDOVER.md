# 交接文档（HANDOVER）

> 写给**接管本项目的新会话**：假设你没有任何上文记忆，读完这一页就能接着干。
> 最后更新：2026-11-30，对应 commit `fa3cdfa`；
> `lint` run #31 全绿；ROM 段整条链路见 `build-rom` run #15（`00`–`07` 全绿）。

## 1. 一页速览

| 项 | 值 |
| --- | --- |
| 仓库 | https://github.com/xinya28/nabu-os4-port （公开） |
| 本地 | `D:\AppData\DSH_WorkSpace\nabu-os4-port` |
| 目标设备 | 小米平板 5（`nabu` / SM8150-AC / 骁龙 860），2560x1600@320 |
| 目标 ROM | 从 OS4（澎湃OS 4 / Android 17）平板移植 + 精简 + 换内核 + 打包 |
| 手段 | hybrid：源机型的 `system/product/system_ext` + nabu 自己的 `vendor/odm/vendor_dlkm` + 本仓库编的 `boot` |
| 构建位置 | GitHub Actions（`lint` / `build-kernel` / `build-rom`） |

**一句话现状**：内核段已在真机验证过；ROM 段整条链路已用真实 OS4 OTA 跑通
（`build-rom` run #15，`profile=minimal`，`00`–`07` 全绿，出包 6.5 GB）。
**但 OS4 能不能在 nabu 上开机仍未验证**——镜像级自检全绿不等于能启动，
现在唯一的前置条件就是真机（见第 3 节第 1 项）。

## 2. 已验证的事实（有据可查）

| 结论 | 证据 |
| --- | --- |
| 内核能编出来、vermagic 正确 | `build-kernel` run #5/#7 全绿；`vermagic = 4.14.180-perf-perf SMP preempt mod_unload modversions aarch64`；`Image` 45 MB、`ARMd` magic 正确、AnyKernel3 zip 22 MB |
| 内核配置符合 vendor 模块要求 | `CONFIG_MODVERSIONS=y / MODULE_UNLOAD=y / KPROBES=y / KSU=y / MODULE_SIG not set` |
| 熄屏挂起可在真机工作 | 更早的真机验证：亮屏 3′20″ 内 0 次挂起；熄屏 `success=14`（详见 `docs/KERNEL.md` §5） |
| 脚本自身无语法/shellcheck 问题 | `lint` run #29 / #31 全绿（含 shellcheck、python 编译、`selftest.sh`、workflow YAML 解析） |
| OS4 固件可获取 | `tools/findrom.js --check`：`cdnorg` 206 / `bigota`·`hugeota` 403；`uke` OTA = 9128560682 B |
| 9 GB 级下载能完成 | run #3 1h43m、#5 4m17s、#6 1h21m、#15 4m27s（同一 URL，速率完全看 CDN）；sha256 `a881da41…121802c8` 每次都校验通过 |
| `02 unpack` 的修复有效 | run #5 / #6 / #8 / #15：`payload.bin` 被正确识别，只解出 system 933 MiB / product 5.6 GiB / system_ext 809 MiB |
| 精简真实生效 | run #8 / #15：`pkgscan` 解析 62 / 153 / 64 个 APK（0 失败），`matchpkg` 命中 21 个包，回收 **857 MiB**；`debloat/packages.txt` 已按真实命中校准 |
| ROM 段整条链路全绿 | run #15：`00`–`07` 全绿；system 908 MiB、system_ext 780 MiB、product 4.9 GiB（切 3 段），共 6.5 GB；`07` 五项（SHA256SUMS / erofs 可解析 / 移植层无阻塞 / MANIFEST）全过 |
| 原厂 nabu 也没有版本化 VNDK，`vndk-33` 是伪前提 | 用 nabu `OS1.0.3.0.TKXCNXM` 的 system 分区（ext4，1.2 GB）实测：解包 3129 个文件，**整棵树没有任何 `*vndk*` 目录**；OS4（uke）也不再声明 `ro.vndk.version`。两边都不是 GSI 式构建 |

**OS4 能在 nabu 上开机：未验证。** 这一条不要在任何文档里写成已验证。

## 3. 待办（按优先级）

1. **真机验证（最高优先，也是现在唯一的前置条件）**：镜像级自检已经全绿，但
   "能不能开机"只能靠设备。先 `fastboot boot out/boot-nabu-os4.img` 确认内核段没退化，
   再按 `docs/PORTING.md` §5 分阶段刷 system 侧（`out/package/` 里的
   `system.img` + `system_ext.img` + `product.img.part-*` 需要先 `cat` 拼回去）。
   出问题时的第一手材料：`adb shell dmesg`、`logcat`（若 adbd 起来了）、
   以及 `work/ported/port-report.md` 与 `out/verify-report.txt`。
2. **按子系统回填状态**：launcher / 输入 / 显示 / 音频 / 相机 …每解决一个就往
   `docs/STATUS.md` 第 2 节加一行（带日志/截图依据）。
3. 想更激进地瘦身再跑 `balanced` / `aggressive`，但每一档都要真机回归；
   `debloat/packages.txt` 的 safe 档已按真实固件校准过（21/34 命中）。
4. 触控笔侧键上报（未实现），见 `docs/KERNEL.md` §4。

> `vndk_image_url` 这个输入仍然保留：它会在 `04 port` 前把给定固件里的
> `lib64|lib/vndk-*` 注入进来。当前**用不上**（nabu 原厂也没有版本化 VNDK，
> 见第 2 节最后一行），但换机型/换 ROM 基线时可能需要。

## 4. 环境陷阱（新会话必读，否则会浪费一小时）

### 4.1 网络

本机**没有 DNS、443 直连被拦**，一切出网必须走 `127.0.0.1:7897` 的 HTTP 代理。

用 `curl` 或系统证书栈会失败（Windows schannel 报
`AcquireCredentialsHandle failed: SEC_E_NO_CREDENTIALS`）。可用的三条路：

```powershell
# git（唯一可用的 git 方式）
git -C <repo> -c http.sslBackend=openssl `
  -c "http.sslCAInfo=C:/Program Files/Git/usr/ssl/certs/ca-bundle.crt" `
  -c http.proxy=http://127.0.0.1:7897 push <url> main

# GitHub API / 日志 / 探测：仓库外的辅助脚本（Node + 手搓 CONNECT 隧道）
node D:\AppData\DSH_WorkSpace\port-tools\ghreq.js GET /repos/xinya28/nabu-os4-port/actions/runs
node D:\AppData\DSH_WorkSpace\port-tools\ghlog.js <job_id> <out.txt>   # 取 job 全量日志
node D:\AppData\DSH_WorkSpace\port-tools\probe.js <url> --range 0-0    # 看 CDN 到底返回什么
```

推送要用一次性 URL（**不要把 token 写进 remote**）：
`https://x-access-token:<TOKEN>@github.com/xinya28/nabu-os4-port.git`，
输出里记得把 token 替换成 `***` 再打印。

### 4.2 凭据

- token 在 `D:\AppData\DSH_WorkSpace\.secrets\gh_token.txt`（**在仓库外**，不要提交）。
- 用户曾在对话里明文贴过一个 PAT，**已提醒撤销**；若当前 token 失效，先问用户要新的，不要猜。

### 4.3 PowerShell 的坑（踩过四次）

- `node -e "..."` 内联脚本只要带中文引号/嵌套引号就会解析失败 → **写成 `.js` 文件再跑**。
- here-string `@'...'@` 必须单独赋值给变量（`$msg = @'` 换行），不能直接当参数。
- `>` 重定向会写 BOM → 用 `ghreq.js --out <file>` / node 自己写文件。
- 控制台代码页是 GBK，`Get-Content` 读 UTF-8 中文会乱码 → 用 `node` 读写，或 `-Encoding UTF8`。

### 4.4 本地没有 bash

`bash -n` 跑不了（Git bash 在沙箱里 `couldn't create signal pipe`）。
**改完 shell 脚本只能在 CI 上验语法**，所以每次 push 都值得看一眼 `lint`。

## 5. 仓库结构（速查）

```
scripts/00..07 + pipeline.sh + lib.sh + image_lib.sh + selftest.sh
tools/  cfg.py(读 TOML) pkgscan.py(AXML→包名) matchpkg.py propset.py
        repack_boot.js(boot v3 换内核) findrom.js(固件解析)
config/ target/nabu.toml  sources.toml(真实代号)  profiles.toml
debloat/ packages.txt(tier 分级)  keep.txt(冲突即 exit 3)
port/   manifest.toml  props/nabu.prop  overlay/
kernel/ source.toml  patches/  configs/  scripts/pack-anykernel.sh
docs/   PORTING KERNEL DEBLOAT CI FIRMWARE STATUS HANDOVER
```

## 6. 已知 bug / 风险清单

| 项 | 状态 |
| --- | --- |
| `02 unpack` 的 `grep` 无命中导致静默退出 | ✅ 已修（进程替换 + `\|\| true`） |
| `unzip -l \| grep -q` 的 SIGPIPE 误判 | ✅ 已修（改用 `grep -c`） |
| 解包属主不还回来，04 收尾 `rm -rf` 崩 | ✅ 已修（`extract_image` 末尾 chown 回当前用户） |
| `harvest_contexts` 的 `find` 缺 `-print0` → 永远收集 0 条 file_contexts | ✅ 已修（run #6 起 763/772/1033 条规则真的进了 mkfs.erofs） |
| 压缩判定靠 `dump.erofs` 文案 → 全部不压缩重打包（product 5.6→6.9 GiB） | ✅ 已修（第一次改成比表观大小，删包后又会翻车；最终读 superblock `feature_incompat`，run #15 为 4.9 GiB） |
| `mkfs.erofs --mount-point` 一律写 `/` → product/system_ext 规则匹配不上 | ✅ 已修（按树里有没有同名顶层目录取值） |
| `profile=none` 仍重打包所有分区 | ✅ 已修（直接透传） |
| apt 源 403 让安装步骤整体挂 | ✅ 已修（摘 microsoft/azure 源 + update 容错）；lint 仍偶发 Ubuntu 源 503，重跑即可 |
| 下载无停滞检测 | ✅ 已修（`--speed-limit` + 断点续传 + `--max-time`） |
| workflow 块标量被顶格续行截断 | ⚠️ **已踩三次**：`--notes-file` 那次、vndk 步骤的 `die` 消息两次（后两次让 `workflow_dispatch` 触发器消失，dispatch 直接 422）。规矩：`run: \|` 里不要写多行 shell 字符串，或者续行缩进必须 ≥ 块缩进 |
| `vndk-33` 缺失 | ❌ **伪前提，已撤**：nabu 原厂 A13 的 system 解包后 3129 个文件里没有任何 `*vndk*` 目录，OS4 也不再声明 `ro.vndk.version`。已删属性、`require_vndk_dir=false` |
| `04 port` 注入 vndk 成功后仍报"缺 vndk" | ✅ 已修（注入后重算 `have_vndk`；当前用不到，保留逻辑） |
| `pkgscan.py` 的 AXML 解析六处布局错误 | ✅ 已修并有 selftest 用例；run #8 / #15 在真实固件上验证（62/153/64 个包、0 失败） |
| `selftest.sh` 没 source `image_lib.sh`，新断言以 `command not found` 假通过 | ✅ 已修（lint #30 抓到的） |
| `debloat/packages.txt` 未校准 | ✅ 已按 run #8 校准（safe 34→21，13 条本固件不存在已注释） |
| `07 verify` 不深度校验被切分的 `product.img.part-*` | ⚠️ 已知（切分后不在 `*.img` 检查范围内，只靠 SHA256SUMS） |
| 9 GB 下载速率不稳（4 分钟 ~ 1h43m） | ⚠️ 建议改用 Release 资产直链 |

## 7. 新会话开工检查单

1. 读 `docs/STATUS.md`（权威状态）与本文第 3 节（待办）。
2. 确认代理与 API 可用：
   `node port-tools/ghreq.js GET /repos/xinya28/nabu-os4-port` （HTTP 200 即可）。
3. 看最近一次 run 是否已把第 3 节第 1 项跑绿；绿了就回填 `STATUS.md`，再进第 2 项。
4. 任何"看起来是脚本 bug"的失败，先去 Actions 日志里找**第一处** `err`/`error`
   （`ghlog.js` 取全量日志），不要按最后一行猜。
