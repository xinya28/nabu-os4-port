# 交接文档（HANDOVER）

> 写给**接管本项目的新会话**：假设你没有任何上文记忆，读完这一页就能接着干。
> 最后更新：2026-11-29，对应 commit `7d76bd0`；
> 该 commit 的 `lint` run #18 全绿；ROM 段实跑记录见 `build-rom` run #6。

## 1. 一页速览

| 项 | 值 |
| --- | --- |
| 仓库 | https://github.com/xinya28/nabu-os4-port （公开） |
| 本地 | `D:\AppData\DSH_WorkSpace\nabu-os4-port` |
| 目标设备 | 小米平板 5（`nabu` / SM8150-AC / 骁龙 860），2560x1600@320 |
| 目标 ROM | 从 OS4（澎湃OS 4 / Android 17）平板移植 + 精简 + 换内核 + 打包 |
| 手段 | hybrid：源机型的 `system/product/system_ext` + nabu 自己的 `vendor/odm/vendor_dlkm` + 本仓库编的 `boot` |
| 构建位置 | GitHub Actions（`lint` / `build-kernel` / `build-rom`） |

**一句话现状**：内核段已全绿并在真机验证过；ROM 段已用真实 OS4 OTA 跑到 `06 package`
（`build-rom` run #6：`00`–`06` 全绿），`07 verify` 只剩 **`vndk-33` 一项红**——缺的是
nabu 原厂 `system.img` 里的 VNDK 库，补上就能全绿（注入链路已实现，见第 3 节第 1 项）。

## 2. 已验证的事实（有据可查）

| 结论 | 证据 |
| --- | --- |
| 内核能编出来、vermagic 正确 | `build-kernel` run #5/#7 全绿；`vermagic = 4.14.180-perf-perf SMP preempt mod_unload modversions aarch64`；`Image` 45 MB、`ARMd` magic 正确、AnyKernel3 zip 22 MB |
| 内核配置符合 vendor 模块要求 | `CONFIG_MODVERSIONS=y / MODULE_UNLOAD=y / KPROBES=y / KSU=y / MODULE_SIG not set` |
| 熄屏挂起可在真机工作 | 更早的真机验证：亮屏 3′20″ 内 0 次挂起；熄屏 `success=14`（详见 `docs/KERNEL.md` §5） |
| 脚本自身无语法/shellcheck 问题 | `lint` run #18 全绿（含 shellcheck、python 编译、`selftest.sh`、workflow YAML 解析） |
| OS4 固件可获取 | `tools/findrom.js --check`：`cdnorg` 206 / `bigota`·`hugeota` 403；`uke` OTA = 9128560682 B |
| 9 GB 级下载能完成 | `build-rom` run #3 1h43m、run #5 4m17s、run #6 1h21m（同一 URL，速率完全看 CDN）；sha256 `a881da419ade07a9168c61bd2540da6d4da66d27092a40a90288e759121802c8` 每次都校验通过 |
| `02 unpack` 的修复有效 | run #5 / #6：`payload.bin` 被正确识别，只解出 system 933 MiB / product 5.6 GiB / system_ext 809 MiB |
| ROM 段能跑到出包 | run #6：`00`–`06` 全绿；system 915 MiB、system_ext 794 MiB、product 5.5 GiB 切 4 段入包，`MANIFEST.json` + `SHA256SUMS` 自校验通过 |
| 07 只剩 vndk 一项 | run #6：`FAIL: 移植层报告里有阻塞问题` —— `ro.vndk.version=33`（我们注入，对齐 nabu 的 Android 13）但镜像里没有 `lib64/vndk-33` |

**OS4 能在 nabu 上开机：未验证。** 这一条不要在任何文档里写成已验证。

## 3. 待办（按优先级）

1. **补 `vndk-33`，让 `07` 转绿（最高优先）**：把 nabu 原厂 `system.img` 传到能公网下载的
   地方（Release 资产直链），然后用新加的 `vndk_image_url` 输入重跑：
   ```bash
   gh workflow run build-rom.yml -f source=uke -f debloat_profile=none \
      -f build_kernel=false -f parts_only=system,product,system_ext \
      -f rom_sha256=a881da419ade07a9168c61bd2540da6d4da66d27092a40a90288e759121802c8 \
      -f vndk_image_url=<nabu system.img 直链>
   ```
   CI 会下载它、解出 system 分区、把 `lib64|lib/vndk-*`（含 `vndk-sp-*`）摊平成
   `--vndk-from` 认的布局，再交给 `04 port`。**接受的输入**（按省事程度排序）：
   1. nabu 的 **OTA zip**（内含 `payload.bin`）—— 用 payload-dumper-go 解出 system；
   2. **裸 `system.img`**（erofs / ext4 / f2fs）；
   3. **sparse 的 `system.img`**（fastboot 包里的分区镜像多是这种，会自动展开）。
   不收 fastboot 的 tgz 整包与 `super.img`：拆超级分区需要 lpunpack，CI 里没装。
   成功标志：`07 verify` 全绿（`out/package/` 里 `system.img`/`system_ext.img`
   + `product.img.part-*` + `MANIFEST.json` + `SHA256SUMS`）。
2. **复跑 `profile=minimal`，验证 `pkgscan` 修复并校准清单**：run #7 第一次真跑 minimal，
   03 退出码 0、日志也写"重打包完成"，但 `pkgscan` 报 `0 packages, 62 unparsed`，
   删除集合是空的 —— **精简实际没生效，只看退出码会误判**。解析器已修（含 selftest 用例），
   复跑时先看日志里的 `pkgscan: N packages`（N 应该上百）和 `matchpkg: 命中 M / 待删 34`，
   再对着 `debloat-report.txt` 的命中/未命中清单校准 `debloat/packages.txt`。
3. 真机阶段验证：`fastboot boot out/boot-nabu-os4.img` → 再刷 system 侧（见 `docs/PORTING.md` §5）。
4. 触控笔侧键上报（未实现），见 `docs/KERNEL.md` §4。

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
| 压缩判定靠 `dump.erofs` 文案 → 全部不压缩重打包（product 5.6→6.9 GiB） | ✅ 已修（改比解包表观大小，run #6 回落 5.5 GiB） |
| `mkfs.erofs --mount-point` 一律写 `/` → product/system_ext 规则匹配不上 | ✅ 已修（按树里有没有同名顶层目录取值） |
| `profile=none` 仍重打包所有分区 | ✅ 已修（直接透传） |
| apt 源 403 让安装步骤整体挂 | ✅ 已修（摘 microsoft/azure 源 + update 容错）；lint 仍偶发 Ubuntu 源 503，重跑即可 |
| 下载无停滞检测 | ✅ 已修（`--speed-limit` + 断点续传 + `--max-time`） |
| workflow 块标量被顶格续行截断 | ✅ 已修（改 `--notes-file`；lint 加 YAML 解析检查） |
| `vndk-33` 缺失（OS4 的 system 只带自己的 vndk） | ⚠️ 待办：用 `vndk_image_url` 注入 nabu 原厂库 |
| `04 port` 注入 vndk 成功后仍报"缺 vndk" | ✅ 已修（注入后重算 `have_vndk`） |
| `pkgscan.py` 的 AXML 解析六处布局错误 | ✅ 已修（`find` 夹具 + selftest 用例覆盖）；**尚未在真实固件上复跑验证** |
| `debloat/packages.txt` 未经真实固件校准 | ⚠️ 待办 |
| `07 verify` 不深度校验被切分的 `product.img.part-*` | ⚠️ 已知（切分后不在 `*.img` 检查范围内，只靠 SHA256SUMS） |
| 9 GB 下载速率不稳（4 分钟 ~ 1h43m） | ⚠️ 建议改用 Release 资产直链 |

## 7. 新会话开工检查单

1. 读 `docs/STATUS.md`（权威状态）与本文第 3 节（待办）。
2. 确认代理与 API 可用：
   `node port-tools/ghreq.js GET /repos/xinya28/nabu-os4-port` （HTTP 200 即可）。
3. 看最近一次 run 是否已把第 3 节第 1 项跑绿；绿了就回填 `STATUS.md`，再进第 2 项。
4. 任何"看起来是脚本 bug"的失败，先去 Actions 日志里找**第一处** `err`/`error`
   （`ghlog.js` 取全量日志），不要按最后一行猜。
