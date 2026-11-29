#!/usr/bin/env bash
# shellcheck shell=bash
#
# 镜像重打包 —— 03_debloat.sh 与 04_port.sh 共用同一套实现。
#
# 为什么单独一个文件：erofs 重打包有三个"错了不报错、只是开不了机"的点：
#   1. 块大小与原镜像不一致 → 部分 bootloader/vendor 的 dm-verity 尺寸假设错位；
#   2. 原镜像有压缩、重打包没压缩 → 分区塞不下（system 往往刚好卡着 super 的剩余空间）；
#   3. 丢了 file_contexts → SELinux 在 enforcing 下把 init 自己拒掉。
# 这三件事集中在这里做，改一次就两个 stage 都受益。
#
# 依赖：lib.sh（log/warn/die/as_root）、mkfs.erofs、dump.erofs、mke2fs。

SELINUX_DIR="${SELINUX_DIR:-$WORK_ROOT/selinux}"

# 从解包树里收集该分区自带的 SELinux 上下文表。
# 命名带分区前缀，避免 system 的 plat_file_contexts 被 product 的同名文件覆盖。
harvest_contexts() {
  local root="$1" part="$2" n=0
  mkdir -p "$SELINUX_DIR"
  # -print0 不能省：read -d '' 只认 NUL 分隔，find 默认按换行输出，
  # 两者不匹配时 read 一路读到 EOF 返回非 0，循环体一次都不执行 ——
  # 结果是"收集到 0 个"却不报错（run #4/#5 就是这样，镜像里其实有 plat_file_contexts）。
  while IFS= read -r -d '' f; do
    cp -f "$f" "$SELINUX_DIR/${part}.$(basename "$f")" && n=$((n + 1))
  done < <(find "$root" -type f -name '*_file_contexts' -print0 2>/dev/null)
  log "file_contexts: 从 $part 收集到 $n 个"
}

# 合并成 mkfs.erofs 能吃的单个文件；system 的放最前面（优先级最低，后者覆盖前者）
merged_contexts() {
  local merged="$SELINUX_DIR/merged_file_contexts"
  mkdir -p "$SELINUX_DIR"
  : > "$merged"
  local part f
  for part in system system_ext product vendor odm; do
    for f in "$SELINUX_DIR/$part".*_file_contexts; do
      [ -f "$f" ] || continue
      cat "$f" >> "$merged"
    done
  done
  # 兜底：任何名字的 *_file_contexts 都收进来
  for f in "$SELINUX_DIR"/*_file_contexts; do
    case "$(basename "$f")" in
      merged_file_contexts) continue ;;
      system.*|system_ext.*|product.*|vendor.*|odm.*) continue ;;
    esac
    [ -f "$f" ] && cat "$f" >> "$merged"
  done
  if [ -s "$merged" ]; then
    log "file_contexts: 合并 $(wc -l < "$merged" | tr -d ' ') 条规则"
    printf '%s\n' "$merged"
  fi
}

# mount_point_for <root> <part> → mkfs.erofs --mount-point 的取值
#
# file_contexts 里的路径是"安装后"的绝对路径（/system/bin/... 、/product/app/...），
# mkfs.erofs 用它去匹配镜像内路径时要靠 --mount-point 补前缀。原来一律写 /，
# 于是 product/system_ext 的规则全都对不上（它们的树根是 etc/ bin/，不是 product/）。
mount_point_for() {
  local root="$1" part="$2"
  # Android 10+ 的 system.img 自带顶层 system/ 目录，挂载点就是 /
  if [ -d "$root/$part" ]; then printf '/\n'; else printf '/%s\n' "$part"; fi
}

# erofs_is_compressed <img> —— 从 superblock 的 feature_incompat 判断原镜像是否压缩过
#
# 判压缩不能靠 dump.erofs 的文案（各版本输出不一致，run #5 里按 'compressed'
# 匹配从未命中），也不能靠"解包表观大小 vs 镜像大小"——后者在删过东西之后会翻车：
# run #14 把 product 删掉 821 MiB 后树变小了，判决就变成"不压缩"，
# 重打包反而从 5.6 GiB 涨到 6.1 GiB。
# superblock 在偏移 1024，feature_incompat 在结构内偏移 80 → 文件偏移 1104（小端 u32）：
#   bit0 = LZ4_0PADDING，bit1 = COMPR_CFGS（有压缩配置）。
erofs_is_compressed() {
  local img="$1" incompat
  incompat="$(od -An -tu4 -j1104 -N4 "$img" 2>/dev/null | tr -d ' ' || true)"
  [ -n "${incompat:-}" ] || return 1
  [ $(( incompat & 3 )) -ne 0 ]
}

# erofs_original_params <img> → 输出 "<block_size> <compression_or_empty>"
erofs_original_params() {
  local img="$1" stat_out bs comp=""
  stat_out="$(dump.erofs -s "$img" 2>/dev/null || true)"
  bs="$(grep -oiE 'block size[: ]+[0-9]+' <<<"$stat_out" | grep -oE '[0-9]+' | head -1 || true)"
  [ -n "${bs:-}" ] || bs=4096
  erofs_is_compressed "$img" && comp="-zlz4hc,10"
  printf '%s %s\n' "$bs" "$comp"
}

repack_erofs() {
  local root="$1" orig="$2" dest="$3" part="${4:-system}"
  local ctx bs comp mp args=()
  ctx="$(merged_contexts)"
  read -r bs comp <<<"$(erofs_original_params "$orig")"
  mp="$(mount_point_for "$root" "$part")"

  args=(-b "$bs" --mount-point="$mp" -T 1230768000)
  [ -n "$comp" ] && args+=("$comp")
  if [ -n "$ctx" ]; then
    args+=(--file-contexts "$ctx")
  else
    warn "没有找到任何 file_contexts，重打包出来的镜像在 enforcing 下可能起不来"
  fi

  log "mkfs.erofs -b $bs --mount-point=$mp ${comp:-不压缩}$( [ -n "$ctx" ] && echo ' + contexts' )"
  as_root mkfs.erofs "${args[@]}" "$dest" "$root" || die "mkfs.erofs 失败（$root）"
  # dump.erofs 的统计开关是 -S（-s 是 superblock，没有 --stat 这个长选项）
  dump.erofs -S "$dest" >/dev/null 2>&1 || die "生成的 erofs 校验失败：$dest"
}

repack_ext4() {
  local root="$1" dest="$2" label="${3:-android}"
  local kb
  kb=$(( $(du -sk "$root" | cut -f1) * 12 / 10 + 32768 ))
  warn "ext4 重打包会丢 SELinux label（非 SELinux 主机写不了 security.* xattr）"
  as_root mke2fs -q -t ext4 -b 4096 -L "$label" -d "$root" -F "$dest" "${kb}K" \
    || die "mke2fs 失败（$root）"
}

# repack_image <root> <orig> <dest> <fs> <label>
repack_image() {
  local root="$1" orig="$2" dest="$3" fs="$4" label="${5:-android}"
  rm -f "$dest"
  case "$fs" in
    erofs) repack_erofs "$root" "$orig" "$dest" "$label" ;;
    ext4)  repack_ext4  "$root" "$dest" "$label" ;;
    f2fs)  die "f2fs 重打包未实现：$label。这类分区用 profile=none 跳过精简/移植" ;;
    *)     die "不支持重打包的分区格式 '$fs'：$label" ;;
  esac
}
