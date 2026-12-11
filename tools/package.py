#!/usr/bin/env python3
"""濹瑶调度 模块打包器

用法:
  python tools/package.py --src . --out dist/moyao-scheduler-v1.0.0.zip
  python tools/package.py --src . --out x.zip --store-webroot   # webroot 不压缩（WebUI 直读更快）
  python tools/package.py --src . --out src.zip --source-only   # 源码包（供 GitHub 网页上传）

规则:
  - 模块包：排除 .git/.github/dist/tools/native/docs/_work/__pycache__
  - 源码包（--source-only）：额外保留 tools/、docs/、.github/、.gitignore，只排除 dist/_work/运行期快照
  - 脚本与二进制置 0755，其余 0644
  - 保证 META-INF/com/google/android/{update-binary,updater-script} 存在（仅模块包校验）
  - 使用 deflate；stored 仅用于 --store-webroot 指定目录
"""
import argparse, os, sys, zipfile, stat, time

EXCLUDE_DIRS = {'.git', '.github', 'dist', 'tools', 'native', '_work', '__pycache__', 'node_modules', 'scratch', 'apk', 'native'}
EXCLUDE_DIRS_SRC = {'.git', 'dist', '_work', '__pycache__', 'node_modules', 'scratch'}
EXCLUDE_FILES = {'.DS_Store', 'Thumbs.db'}
# 运 行期生成物：任何情况下都不进包
RUNTIME_FILES = {'dashboard.json', 'dashboard.js', 'index.tpl.html',
                 'dashboard.json.tmp', 'dashboard.js.tmp', 'index.html.tmp',
                 'last_apply.snap'}
EXEC_EXT = {'.sh'}


def collect(src, source_only=False):
    items = []
    skip_dirs = EXCLUDE_DIRS_SRC if source_only else EXCLUDE_DIRS
    for root, dirs, files in os.walk(src):
        dirs[:] = [d for d in dirs if d not in skip_dirs]
        for f in files:
            if f in EXCLUDE_FILES or f in RUNTIME_FILES:
                continue
            if f.endswith(('.pyc', '.bak', '.zip', '.tar', '.log', '.pid', '.tmp')):
                continue
            p = os.path.join(root, f)
            rel = os.path.relpath(p, src).replace('\\', '/')
            items.append(rel)
    items.sort()
    return items



def mode_of(rel):
    base = os.path.basename(rel)
    if rel.startswith('scripts/') or base in ('customize.sh', 'service.sh', 'action.sh', 'uninstall.sh', 'update-binary'):
        return 0o100755
    if base == 'updater-script':
        return 0o100644
    return 0o100644


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--src', default='.')
    ap.add_argument('--out', required=True)
    ap.add_argument('--store-webroot', action='store_true')
    ap.add_argument('--source-only', action='store_true',
                    help='打源码包（含 tools/docs/.github，供 GitHub 网页上传）')
    ap.add_argument('--mtime', type=int, default=1735689600)  # 2025-01-01 固定，便于复现
    a = ap.parse_args()

    src = os.path.abspath(a.src)
    names = collect(src, a.source_only)
    stem = os.path.basename(src.rstrip('\\/'))
    out = os.path.abspath(a.out)
    os.makedirs(os.path.dirname(out), exist_ok=True)

    need = (['module.prop', 'README.md', 'scripts/ctl.sh'] if a.source_only else
            ['module.prop', 'customize.sh', 'service.sh', 'action.sh',
             'META-INF/com/google/android/update-binary', 'webroot/index.html', 'scripts/ctl.sh'])
    miss = [n for n in need if n not in names]
    if miss:
        print('缺少必要文件:', miss, file=sys.stderr)
        return 2

    total = 0
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED, compresslevel=9) as z:
        for rel in names:
            p = os.path.join(src, rel)
            data = open(p, 'rb').read()
            total += len(data)
            zi = zipfile.ZipInfo(rel, time.gmtime(a.mtime)[:6])
            zi.external_attr = mode_of(rel) << 16
            zi.compress_type = zipfile.ZIP_STORED if (a.store_webroot and rel.startswith('webroot/')) else zipfile.ZIP_DEFLATED
            zi.create_system = 3
            z.writestr(zi, data)
    size = os.path.getsize(out)
    print(f'打包完成: {out}')
    print(f'  条目 {len(names)}  原始 {total/1024:.0f} KB  压缩后 {size/1024:.0f} KB  '
          f'压缩率 {(1-size/max(1,total))*100:.1f}%')
    for n in need:
        print('   ✓', n)
    return 0


if __name__ == '__main__':
    sys.exit(main())
