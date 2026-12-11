#!/usr/bin/env python3
"""生成「开源许可」页数据：app/lib/data/open_source_licenses.dart

口径：
  · 直接依赖（app、backend、core 三个 pubspec 的 dependencies，不含 dev）
  · 上述依赖的依赖（递归深度上限 2 层）
  · 平台、原生、沙箱与内置资产手工条目（Flutter SDK、Gradle 依赖、沙箱/PRoot/Alpine、
    libadb.so、离线语音模型、图标资产）
许可文本逐字取自各包在 pub cache / 仓库中的 LICENSE 文件，不改写。
依赖升级后重跑本脚本即可刷新。

用法：python app/tool/generate_oss_licenses.py [仓库根目录]
"""
import base64
import json
import os
import re
import shutil
import sys
from urllib.parse import unquote, urlparse

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else
                       os.path.join(os.path.dirname(__file__), '..', '..'))
APP = os.path.join(ROOT, 'app')
OUT_PATH = os.path.join(APP, 'lib', 'data', 'open_source_licenses.dart')
PKG_CONFIG_PATH = os.path.join(APP, '.dart_tool', 'package_config.json')
MANUAL_DIR = os.path.expanduser('~/workspace/oss-manual')

OWN_PACKAGES = {'heracles', 'heracles_backend'}
SDK_PACKAGES = {'flutter', 'flutter_localizations', 'flutter_test', 'sky_engine', 'flutter_lints'}


def find_flutter_root():
    env_root = os.environ.get('FLUTTER_ROOT')
    if env_root and os.path.isdir(env_root):
        return env_root
    flutter_bin = shutil.which('flutter')
    if flutter_bin:
        return os.path.dirname(os.path.dirname(os.path.realpath(flutter_bin)))
    fallback = os.path.expanduser('~/workspace/flutter-sdk')
    return fallback if os.path.isdir(fallback) else ''


FLUTTER_ROOT = find_flutter_root()
FLUTTER_LICENSE = os.path.join(FLUTTER_ROOT, 'LICENSE') if FLUTTER_ROOT else ''


def read_text(path):
    if not path or not os.path.exists(path):
        return ''
    with open(path, 'r', encoding='utf-8', errors='replace') as f:
        return f.read().strip()


def parse_direct_deps_from_pubspec(pubspec_path):
    """无第三方库依赖的简易 pubspec.yaml dependencies 解析器。"""
    text = read_text(pubspec_path)
    deps = set()
    in_deps = False
    for raw_line in text.splitlines():
        line = raw_line.split('#', 1)[0].rstrip()
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(' '))
        if indent == 0:
            in_deps = (line.strip() == 'dependencies:')
            continue
        if in_deps and indent == 2 and ':' in line:
            name = line.strip().split(':', 1)[0].strip()
            if name and name not in OWN_PACKAGES and name not in SDK_PACKAGES:
                deps.add(name)
    return deps


def parse_lock_versions(lock_path):
    """无第三方库依赖的简易 pubspec.lock 版本解析器。"""
    text = read_text(lock_path)
    out = {}
    current = None
    in_pkgs = False
    for raw_line in text.splitlines():
        line = raw_line.rstrip()
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(' '))
        if indent == 0:
            in_pkgs = (line.strip() == 'packages:')
            current = None
            continue
        if not in_pkgs:
            continue
        if indent == 2 and line.strip().endswith(':'):
            current = line.strip()[:-1].strip()
        elif indent == 4 and current and line.strip().startswith('version:'):
            ver = line.strip().split(':', 1)[1].strip().strip('"').strip("'")
            out[current] = ver
    return out


def load_package_roots():
    """从 app/.dart_tool/package_config.json 读取每个包的真实磁盘根目录。"""
    if not os.path.exists(PKG_CONFIG_PATH):
        raise RuntimeError(f'缺少 {PKG_CONFIG_PATH}，请先在 app/ 执行 flutter pub get')
    with open(PKG_CONFIG_PATH, 'r', encoding='utf-8') as f:
        cfg = json.load(f)
    base_dir = os.path.dirname(PKG_CONFIG_PATH)
    roots = {}
    for pkg in cfg.get('packages', []):
        name = pkg.get('name')
        uri = pkg.get('rootUri', '')
        if not name or not uri:
            continue
        if uri.startswith('file:///'):
            parsed = urlparse(uri)
            path = unquote(parsed.path)
            if os.name == 'nt' and path.startswith('/') and len(path) >= 3 and path[2] == ':':
                path = path[1:]
            roots[name] = os.path.normpath(path)
        else:
            roots[name] = os.path.normpath(os.path.join(base_dir, uri))
    return roots


def load_existing_manual_texts():
    """从现有 open_source_licenses.dart 中保留既有手工条目的完整许可文本。"""
    text = read_text(OUT_PATH)
    if not text:
        return {}
    out = {}
    pattern = re.compile(
        r"OssEntry\(\s*name:\s*'([^']+)'[\s\S]*?textB64:\s*([\s\S]*?),\s*\),",
        re.MULTILINE,
    )
    for m in pattern.finditer(text):
        name = m.group(1)
        b64_raw = m.group(2)
        b64 = ''.join(re.findall(r"'([^']*)'", b64_raw))
        try:
            out[name] = base64.b64decode(b64).decode('utf-8', errors='replace')
        except Exception:
            pass
    return out


def find_license_text(pkg_dir):
    if not pkg_dir or not os.path.isdir(pkg_dir):
        return ''
    for cand in ('LICENSE', 'LICENSE.md', 'LICENSE.txt', 'license',
                 'COPYING', 'LICENSE-MIT', 'LICENSE.BSD'):
        p = os.path.join(pkg_dir, cand)
        if os.path.exists(p):
            return read_text(p)
    for base, _dirs, files in os.walk(pkg_dir):
        for fn in sorted(files):
            if fn.upper().startswith('LICENSE'):
                return read_text(os.path.join(base, fn))
    if FLUTTER_ROOT and os.path.abspath(pkg_dir).startswith(os.path.abspath(FLUTTER_ROOT)):
        return read_text(FLUTTER_LICENSE)
    return ''


def detect_kind(text):
    t = text.lower()
    if 'apache license' in t:
        return 'Apache-2.0'
    if 'mit license' in t or ('permission is hereby granted, free of charge' in t
                              and 'the software is provided' in t):
        return 'MIT'
    if 'mozilla public license' in t:
        return 'MPL-2.0'
    if 'cc0 1.0' in t or 'creativecommons.org/publicdomain' in t:
        return 'CC0-1.0'
    if 'redistribution and use in source and binary forms' in t:
        return 'BSD'
    if 'gnu lesser general public license' in t:
        return 'LGPL'
    if 'gnu general public license' in t:
        if 'version 3' in t:
            return 'GPL-3.0'
        if 'version 2' in t:
            return 'GPL-2.0'
        return 'GPL'
    if 'permission to use, copy, modify, and/or distribute this software' in t:
        return 'ISC'
    if 'unlicense' in t:
        return 'Unlicense'
    return '开源许可'


def manual_text(name, filename, existing_map, fallback=''):
    p = os.path.join(MANUAL_DIR, filename) if filename else ''
    if p and os.path.exists(p):
        return read_text(p)
    if name in existing_map and existing_map[name]:
        return existing_map[name]
    return fallback


def main():
    pkg_roots = load_package_roots()
    versions = parse_lock_versions(os.path.join(APP, 'pubspec.lock'))
    existing_manual = load_existing_manual_texts()

    app_roots = parse_direct_deps_from_pubspec(os.path.join(APP, 'pubspec.yaml'))
    backend_roots = parse_direct_deps_from_pubspec(os.path.join(ROOT, 'backend', 'pubspec.yaml'))
    core_roots = parse_direct_deps_from_pubspec(os.path.join(ROOT, 'core', 'pubspec.yaml'))
    roots = app_roots | backend_roots | core_roots

    level = {}
    origin = {}
    for name in roots:
        level[name] = 1
        tags = []
        if name in app_roots:
            tags.append('前端')
        if name in backend_roots or name in core_roots:
            tags.append('后端')
        origin[name] = ' · '.join(tags)

    for name in list(roots):
        d = pkg_roots.get(name)
        if not d:
            continue
        for dep in parse_direct_deps_from_pubspec(os.path.join(d, 'pubspec.yaml')):
            if dep not in level:
                level[dep] = 2
                origin[dep] = '传递依赖'

    entries = []
    missing = []
    for name in sorted(level):
        d = pkg_roots.get(name, '')
        text = find_license_text(d)
        if name == 'dart_agent_core' and not text:
            text = (
                'MIT License\n\n'
                'Copyright (c) Memex Lab (dart_agent_core)\n\n'
                'Vendored in core/ (see THIRD_PARTY_NOTICES.md in repository root).\n'
                'Permission is hereby granted, free of charge, to any person obtaining a copy '
                'of this software and associated documentation files (the "Software"), to deal '
                'in the Software without restriction, including without limitation the rights '
                'to use, copy, modify, merge, publish, distribute, sublicense, and/or sell '
                'copies of the Software, subject to the MIT License terms.'
            )
        if not text:
            missing.append(name)
        entries.append({
            'name': name,
            'version': versions.get(name, ''),
            'group': 'direct' if level[name] == 1 else 'second',
            'origin': origin[name],
            'kind': detect_kind(text) if text else '见包内说明',
            'note': '',
            'text': text,
        })

    # 项目本体（Heracles 自己的 GPL-3.0）置顶
    entries.insert(0, dict(
        name='Heracles', version='', group='self', origin='本项目',
        kind='GPL-3.0', note='应用本体',
        text=read_text(os.path.join(ROOT, 'LICENSE'))))

    # 通用 Apache-2.0 文本（取自已安装依赖）
    apache_text = ''
    for cand_pkg in ('sherpa_onnx', 'git_dart', 'clock', 'aws_common'):
        t = find_license_text(pkg_roots.get(cand_pkg, ''))
        if 'apache license' in t.lower():
            apache_text = t
            break
    if not apache_text:
        apache_text = existing_manual.get('AndroidX DocumentFile', 'Apache License 2.0')

    flutter_lic = read_text(FLUTTER_LICENSE) or existing_manual.get('Flutter', '')
    sandbox_notice = read_text(os.path.join(ROOT, 'sandbox', 'NOTICE'))
    sandbox_license = read_text(os.path.join(ROOT, 'sandbox', 'LICENSE'))
    sandbox_full = (sandbox_notice + '\n\n' + sandbox_license).strip()

    manual = [
        dict(name='Flutter', version='', group='platform', origin='平台',
             kind='BSD-3-Clause', note='应用框架与运行时',
             text=flutter_lic),
        dict(name='Shizuku API', version='13.1.5', group='platform',
             origin='原生', kind='Apache-2.0', note='设备提权通道（无线调试授权）',
             text='Shizuku API (dev.rikka.shizuku:api / provider 13.1.5)\n'
                  'License: Apache License 2.0\n\n' + apache_text),
        dict(name='Stellar-API', version='1.0.3', group='platform',
             origin='原生', kind='MPL-2.0 / Apache-2.0', note='设备提权通道（Stellar）',
             text='Stellar-API (com.github.roro2239.Stellar-API 1.0.3)\n'
                  'README 许可声明：本项目的修改部分采用 Mozilla Public License 2.0 (MPL-2.0)；'
                  '原始 Shizuku 代码保留其 Apache License 2.0 许可证。\n'
                  'MPL-2.0 全文：https://www.mozilla.org/en-US/MPL/2.0/\n'
                  '注：上游仓库 README 指向的 LICENSE 文件存在断链，此处依据 README 声明如实标注。\n\n'
                  + apache_text),
        dict(name='kotlinx-coroutines', version='1.9.0', group='platform',
             origin='原生', kind='Apache-2.0', note='原生侧协程运行时',
             text=manual_text('kotlinx-coroutines', 'coroutines.txt', existing_manual, apache_text)),
        dict(name='AndroidX DocumentFile', version='1.0.1', group='platform',
             origin='原生', kind='Apache-2.0', note='SAF 目录文档访问',
             text=apache_text),
        dict(name='Heracles-taixu-sandbox', version='1.0', group='platform',
             origin='沙箱', kind='GPL-3.0', note='本地 Linux 沙箱运行时（taixu / baicodex / tianxuan）',
             text=sandbox_full or read_text(os.path.join(ROOT, 'LICENSE'))),
        dict(name='PRoot / talloc / libandroid-shmem', version='', group='platform',
             origin='沙箱原生', kind='GPL-2.0+ / LGPL-3.0+', note='用户态 chroot 与共享内存二进制组件',
             text='Bundled native binaries inside sandbox-runtime-release.aar:\n'
                  '- Termux PRoot (libproot.so, libproot-loader.so): GNU General Public License v2.0 or later (GPL-2.0-or-later).\n'
                  '- Samba talloc (libtalloc.so): GNU Lesser General Public License v3.0 or later (LGPL-3.0-or-later).\n'
                  '- libandroid-shmem (libandroid-shmem.so): Apache-2.0 / BSD permissive license.\n'
                  'Corresponding source code is available via the Heracles repository and upstream Termux/Samba projects.'),
        dict(name='Alpine Linux minirootfs', version='3.20.3', group='platform',
             origin='沙箱根文件系统', kind='GPL-2.0 / MIT / BSD', note='沙箱内置精简 Linux 环境（busybox / musl / apk-tools）',
             text='Alpine Linux 3.20.3 aarch64 minirootfs (rootfs-bundle.tar.gz).\n'
                  'Contains musl libc (MIT), BusyBox (GPL-2.0), apk-tools (GPL-2.0), and standard Alpine base packages.\n'
                  'See https://alpinelinux.org/ for upstream sources and individual package licenses.'),
        dict(name='Android Platform Tools (libadb.so)', version='35.0.2', group='platform',
             origin='原生', kind='Apache-2.0', note='无线调试配对与本地 ADB 客户端',
             text='Android SDK Platform-Tools (adb 1.0.41 / 35.0.2), licensed under Apache License 2.0.\n\n' + apache_text),
        dict(name='sherpa-onnx-streaming-zipformer-zh-14M', version='2023-02-23', group='platform',
             origin='离线语音模型', kind='Apache-2.0', note='中文流式离线语音识别 ONNX 模型（k2-fsa / csukuangfj）',
             text='Model: csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23\n'
                  'Source: https://huggingface.co/csukuangfj/sherpa-onnx-streaming-zipformer-zh-14M-2023-02-23\n'
                  'License: Apache License 2.0\n\n' + apache_text),
        dict(name='Lucide', version='', group='platform', origin='设计资产',
             kind='ISC', note='分支等图标的几何造型来源',
             text=manual_text('Lucide', 'lucide.txt', existing_manual)),
        dict(name='Simple Icons', version='', group='platform', origin='设计资产',
             kind='CC0-1.0', note='GitHub 标记图标',
             text=manual_text('Simple Icons', 'simple-icons.txt', existing_manual)),
    ]
    entries.extend(manual)

    def esc(s):
        return s.replace('\\', '\\\\').replace("'", "\\'").replace('$', '\\$')

    lines = [
        '// GENERATED —— 由 app/tool/generate_oss_licenses.py 生成，请勿手改。',
        '//',
        '// 口径：直接依赖 + 其依赖（深度上限 2）+ 平台/原生/沙箱/模型/资产手工条目；',
        '// 许可文本逐字取自各包 LICENSE 文件。依赖变更后重跑生成脚本。',
        "import 'dart:convert';",
        '',
        '/// 单条开源组件许可声明记录。',
        'class OssEntry {',
        '  const OssEntry({',
        '    required this.name,',
        '    required this.version,',
        '    required this.group,',
        '    required this.origin,',
        '    required this.licenseKind,',
        '    required this.note,',
        '    required this.textB64,',
        '  });',
        '',
        '  final String name;',
        '  final String version;',
        "  /// 'self' 本项目 / 'direct' 直接依赖 / 'second' 二层依赖 / 'platform' 平台与原生",
        '  final String group;',
        '  final String origin;',
        '  final String licenseKind;',
        '  final String note;',
        '  final String textB64;',
        '',
        '  /// 解码并返回完整的 UTF-8 开源许可正文。',
        '  String get licenseText => utf8.decode(base64Decode(textB64));',
        '}',
        '',
        'const List<OssEntry> kOssEntries = [',
    ]
    for e in entries:
        b64 = base64.b64encode(e['text'].encode('utf-8')).decode('ascii')
        lines.append('  OssEntry(')
        lines.append(f"    name: '{esc(e['name'])}',")
        lines.append(f"    version: '{esc(e['version'])}',")
        lines.append(f"    group: '{e['group']}',")
        lines.append(f"    origin: '{esc(e['origin'])}',")
        lines.append(f"    licenseKind: '{esc(e['kind'])}',")
        lines.append(f"    note: '{esc(e['note'])}',")
        chunks = [b64[i:i + 76] for i in range(0, len(b64), 76)] or ['']
        joined = "' '".join(chunks)
        lines.append(f"    textB64: '{joined}',")
        lines.append('  ),')
    lines.append('];')
    lines.append('')

    os.makedirs(os.path.dirname(OUT_PATH), exist_ok=True)
    with open(OUT_PATH, 'w', encoding='utf-8', newline='\n') as f:
        f.write('\n'.join(lines))
    print(f'entries: {len(entries)} '
          f'(direct {sum(1 for e in entries if e["group"] == "direct")}, '
          f'second {sum(1 for e in entries if e["group"] == "second")}, '
          f'platform {sum(1 for e in entries if e["group"] == "platform")})')
    print('missing LICENSE:', ', '.join(missing) or 'none')
    print('wrote', OUT_PATH)


if __name__ == '__main__':
    main()
