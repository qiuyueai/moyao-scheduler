#!/usr/bin/env python3
"""WebUI 构建：把 webroot/src/*.js 内联进 index.html 的占位注释里。

用法：
    python tools/build_webui.py --src . [--check]

占位格式（放在 index.html 的 <script> 内）：
    /* @@INJECT:power-chart */

构建时整行会被替换为 webroot/src/power-chart.js 的内容。
改动后必须重新构建，否则发布包里的 index.html 仍是旧代码。
"""
import argparse
import os
import re
import sys

if hasattr(sys.stdout, 'reconfigure'):
    sys.stdout.reconfigure(encoding='utf-8')

PLACEHOLDER = re.compile(r'^([ \t]*)/\* @@INJECT:([a-zA-Z0-9_-]+) \*/[ \t]*$', re.M)


def build(src_root, check_only=False):
    # 输入优先用带占位的 index.src.html，输出始终是 index.html
    src_html = os.path.join(src_root, 'webroot', 'index.src.html')
    html_path = os.path.join(src_root, 'webroot', 'index.html')
    out_path = html_path
    if os.path.isfile(src_html):
        html_path = src_html
    src_dir = os.path.join(src_root, 'webroot', 'src')

    if not os.path.isfile(html_path):
        print(f'✗ 找不到 {html_path}')
        return 1

    html = open(html_path, encoding='utf-8', newline='').read().replace('\r\n', '\n')
    found = PLACEHOLDER.findall(html)

    if not found:
        print('· 没有 @@INJECT 占位，跳过构建')
        return 0

    if check_only:
        print(f'· 占位: {", ".join(found)}')
        missing = [n for n in found if not os.path.isfile(os.path.join(src_dir, n + '.js'))]
        if missing:
            print(f'✗ 缺少源文件: {", ".join(missing)}')
            return 1
        print('✓ 占位与源文件齐全')
        return 0

    def repl(m):
        indent, name = m.group(1), m.group(2)
        f = os.path.join(src_dir, name + '.js')
        if not os.path.isfile(f):
            print(f'✗ 缺少 webroot/src/{name}.js')
            return m.group(0)
        code = open(f, encoding='utf-8', newline='').read().replace('\r\n', '\n').rstrip('\n')
        # 加一行来源标记，便于排查
        body = '\n'.join(indent + ln if ln.strip() else ln for ln in code.split('\n'))
        print(f'  ↳ 内联 {name}.js ({len(code)} 字节)')
        return f'{indent}/* ===== 内联自 webroot/src/{name}.js ===== */\n{body}\n{indent}/* ===== {name}.js 结束 ===== */'

    out = PLACEHOLDER.sub(repl, html)
    if out == html:
        print('· 内容未变化')
        return 0

    open(out_path, 'w', encoding='utf-8', newline='\n').write(out)
    print(f'✓ 构建完成: {os.path.basename(html_path)} → index.html  {len(html)} → {len(out)} 字节')
    return 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', default='.', help='项目根目录')
    ap.add_argument('--check', action='store_true', help='只检查占位与源文件是否齐全')
    a = ap.parse_args()
    return build(a.src, a.check)


if __name__ == '__main__':
    sys.exit(main())
