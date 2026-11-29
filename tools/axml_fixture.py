#!/usr/bin/env python3
"""生成合成的二进制 AndroidManifest.xml（AXML）夹具，供 selftest 验证 pkgscan.py。

为什么要它：AXML 的头几个字段（chunk 头、字符串池起始偏移、START_ELEMENT 的
attrExt、UTF-16 池的长度域）只差几个字节，写错时不会报错，只会"一个包名都解不出来"。
放在 CI 里跑，这类回归能在 2 分钟内暴露，而不是等一轮 350 分钟的构建。

用法：
    axml_fixture.py <输出目录>      # 生成 4 个形态各异的 APK

覆盖：
    utf8_raw     UTF-8 池 + package 带 rawValue（aapt2 常见）
    utf8_typed   UTF-8 池 + package 没有 rawValue，只能读 typed value
    utf16_raw    UTF-16 池（老 aapt 产物）
    split        带 split 属性的拆分 APK
"""
import os
import struct
import sys
import zipfile

RES_XML_TYPE = 0x0003
RES_STRING_POOL_TYPE = 0x0001
RES_XML_RESOURCE_MAP_TYPE = 0x0180
RES_XML_START_ELEMENT_TYPE = 0x0102
RES_XML_END_ELEMENT_TYPE = 0x0103
NO_ENTRY = 0xFFFFFFFF


def _len8(n):
    """UTF-8 池的长度域：1 或 2 字节，高位置 1 表示占两字节。"""
    if n < 0x80:
        return bytes([n])
    return bytes([(n >> 8) | 0x80, n & 0xFF])


def _len16(n):
    """UTF-16 池的长度域：1 个 u16，超过 0x7FFF 时高位置 1 并再跟一个 u16。"""
    if n > 0x7FFF:
        return struct.pack("<HH", (n >> 16) | 0x8000, n & 0xFFFF)
    return struct.pack("<H", n)


def string_pool(strings, utf8=True):
    data = b""
    offsets = []
    for s in strings:
        offsets.append(len(data))
        if utf8:
            raw = s.encode("utf-8")
            data += _len8(len(s)) + _len8(len(raw)) + raw + b"\x00"
        else:
            data += _len16(len(s)) + s.encode("utf-16-le") + b"\x00\x00"
    while len(data) % 4:
        data += b"\x00"
    header_size = 28
    strings_start = header_size + 4 * len(strings)
    size = strings_start + len(data)
    out = struct.pack("<HHIIIIII", RES_STRING_POOL_TYPE, header_size, size,
                      len(strings), 0, 0x100 if utf8 else 0, strings_start, 0)
    out += struct.pack("<%dI" % len(strings), *offsets)
    return out + data


def start_element(name_idx, attrs, line=1):
    """attrs: [(ns, name_idx, raw_idx, dtype, data)]，每项 20 字节。"""
    header_size = 16
    attr_size = 20
    size = header_size + attr_size + attr_size * len(attrs)
    out = struct.pack("<HHIIIIIHHHHHH", RES_XML_START_ELEMENT_TYPE, header_size,
                      size, line, NO_ENTRY, NO_ENTRY, name_idx,
                      attr_size, attr_size, len(attrs), 0, 0, 0)
    for ns, aname, raw, dtype, data in attrs:
        out += struct.pack("<IIIHBBI", ns, aname, raw, 8, 0, dtype, data)
    return out


def end_element(name_idx, line=1):
    return struct.pack("<HHIIIII", RES_XML_END_ELEMENT_TYPE, 16, 24, line,
                       NO_ENTRY, NO_ENTRY, name_idx)


def build_manifest(pkg, split=None, typed_only=False, utf8=True, version_code=42):
    strings = ["manifest", "package", "versionCode", "split", pkg]
    if split:
        strings.append(split)
    idx = {s: i for i, s in enumerate(strings)}

    attrs = [
        (NO_ENTRY, idx["package"], NO_ENTRY if typed_only else idx[pkg], 0x03, idx[pkg]),
        (NO_ENTRY, idx["versionCode"], NO_ENTRY, 0x10, version_code),
    ]
    if split:
        attrs.append((NO_ENTRY, idx["split"], idx[split], 0x03, idx[split]))

    body = string_pool(strings, utf8=utf8)
    body += struct.pack("<HHI", RES_XML_RESOURCE_MAP_TYPE, 8, 8)
    body += start_element(idx["manifest"], attrs)
    body += end_element(idx["manifest"])
    return struct.pack("<HHI", RES_XML_TYPE, 8, 8 + len(body)) + body


CASES = [
    ("system/app/MiuiVideo/MiuiVideo.apk", dict(pkg="com.miui.video")),
    ("system/app/TypedOnly/TypedOnly.apk", dict(pkg="com.miui.compass", typed_only=True)),
    ("product/priv-app/OldAapt/OldAapt.apk", dict(pkg="com.miui.notes", utf8=False)),
    ("system/priv-app/SplitBase/SplitBase.apk",
     dict(pkg="com.miui.player", split="config.arm64")),
]


def main():
    if len(sys.argv) < 2:
        print("usage: axml_fixture.py <outdir>", file=sys.stderr)
        return 2
    root = sys.argv[1]
    for rel, kw in CASES:
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        manifest = build_manifest(**kw)
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("AndroidManifest.xml", manifest)
            zf.writestr("classes.dex", b"dex\n035\x00")
    return 0


if __name__ == "__main__":
    sys.exit(main())
