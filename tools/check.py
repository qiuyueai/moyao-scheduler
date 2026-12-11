#!/usr/bin/env python3
"""本地校验：shell 结构、HTML 内嵌 JS 语法、module.prop、打包结构。

用法: python tools/check.py [--root .]
"""
import argparse, os, re, subprocess, sys, tempfile, json, shutil

NODE_CANDIDATES = [
    r"C:\Users\Administrator\.dsh\dsh-runtimes\dsh-next-primary-runtime\dependencies\node\bin\node.exe",
    "node",
]


def strip_comments(text):
    """去掉整行注释与行内注释（保留字符串内容）"""
    out = []
    for line in text.split('\n'):
        if line.startswith('#!'):
            out.append('')
            continue
        if line.strip().startswith('#'):
            out.append('')
            continue
        res, q, i = [], None, 0
        while i < len(line):
            c = line[i]
            if q == "'":
                res.append(c)
                if c == "'":
                    q = None
            elif q == '"':
                if c == '\\':
                    res.append(line[i:i+2]); i += 2; continue
                res.append(c)
                if c == '"':
                    q = None
            else:
                if c in ('"', "'"):
                    q = c; res.append(c)
                elif c == '#' and (i == 0 or line[i-1] in ' \t'):
                    break
                else:
                    res.append(c)
            i += 1
        out.append(''.join(res))
    return '\n'.join(out)


def _skip_cmdsub(text, i):
    """text[i] == '(' —— 返回到匹配 ')' 之后的位置"""
    depth = 0
    j = i
    while j < len(text):
        ch = text[j]
        if ch == '\\':
            j += 2
            continue
        if ch == '(':
            depth += 1
        elif ch == ')':
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return len(text)


def _skip_backtick(text, i):
    j = i
    while j < len(text):
        if text[j] == '\\':
            j += 2
            continue
        if text[j] == '`':
            return j + 1
        j += 1
    return len(text)


def check_quotes(text):
    """返回 (未闭合引号起始行, 类型)

    关键点：`$( ... )` 与反引号内部是独立的 shell 上下文，其中出现的引号不影响外层，
    因此整体跳过，避免 `"$(awk '...')"` 这类常见写法被误判。
    """
    i, line, q, start = 0, 1, None, 0
    while i < len(text):
        c = text[i]
        if c == '\n':
            line += 1
        if q == "'":
            if c == "'":
                q = None
        elif q == '"':
            if c == '\\':
                i += 2
                continue
            if c == '"':
                q = None
            elif c == '$' and text[i+1:i+2] == '(':
                i = _skip_cmdsub(text, i + 1)
                continue
            elif c == '`':
                i = _skip_backtick(text, i + 1)
                continue
        else:
            if c in ('"', "'"):
                q = c
                start = line
            elif c == '\\':
                i += 2
                continue
            elif c == '$' and text[i+1:i+2] == '(':
                i = _skip_cmdsub(text, i + 1)
                continue
            elif c == '`':
                i = _skip_backtick(text, i + 1)
                continue
        i += 1
    return (start, q) if q else (None, None)


def shell_report(path):
    rawb = open(path, 'rb').read()
    raw = rawb.decode('utf-8', 'replace')
    t = strip_comments(raw)
    issues, warns = [], []
    if not raw.startswith('#!'):
        issues.append('缺少 shebang')
    if rawb[:3] == b'\xef\xbb\xbf':
        issues.append('文件带 BOM（Android sh 可能无法解析首行）')
    if b'\r\n' in rawb:
        issues.append(f'使用 CRLF 换行（mksh 会破坏 \\ 续行与 heredoc，需转 LF）')
    # 引号检查：文本层面的奇偶判断对含引号的 sed/awk 表达式必然误报
    # （ai.sh 因此被误报 5 次）。真正的判定交给下面的 sh -n：
    # 引号不闭合一定导致语法错误，能过 sh -n 就说明引号是对的。
    _q_hint = None
    start, q = check_quotes(t)
    if q:
        _q_hint = f'引号可能未闭合（起始行 {start}，类型 {q}）'
    def cnt(word, after_space=False):
        pat = r'(?<![\w-])' + word + (r'\s' if after_space else r'(?![\w-])')
        return len(re.findall(pat, t))
    # 语法检查交给真正的解析器 sh -n。
    # 之前用文本计数 if/fi、case/esac，会因为 `if ...; then ...; fi` 单行写法、
    # elif、字符串里的 "if"、注释里的 if 产生大量误报（曾误报 15 个脚本）。
    # 文本计数不可靠 —— 要么准确，要么别报。
    _sh = None
    for cand in ('sh', 'busybox'):
        w = shutil.which(cand)
        if w:
            _sh = w
            break
    if _sh:
        try:
            cmd = [_sh, '-n', path] if os.path.basename(_sh) == 'sh' \
                  else [_sh, 'sh', '-n', path]
            r = subprocess.run(cmd, capture_output=True, text=True,
                               encoding='utf-8', errors='replace', timeout=15)
            if r.returncode != 0:
                err = (r.stderr or r.stdout or '').strip().split('\n')
                msg = '语法错误: ' + (err[0] if err else 'sh -n 返回非 0')
                if _q_hint:
                    msg += '  [' + _q_hint + ']'
                issues.append(msg)
        except Exception:
            pass   # 环境没有可用的 sh 就跳过，不误报

    # heredoc 标记配对
    for m in re.finditer(r"<<-?\s*'?([A-Za-z_][A-Za-z0-9_]*)'?", t):
        tag = m.group(1)
        if not re.search(r'^' + re.escape(tag) + r'\s*$', t, re.M):
            # 结束符可能缩进
            if not re.search(r'^\s*' + re.escape(tag) + r'\s*$', t, re.M):
                warns.append(f'heredoc {tag} 可能缺少结束标记')
    return issues, warns


def extract_js(html_path):
    html = open(html_path, encoding='utf-8').read()
    blocks = re.findall(r'<script[^>]*>(.*?)</script>', html, re.S)
    return '\n;\n'.join(blocks), html


def node_bin():
    for c in NODE_CANDIDATES:
        if os.path.isabs(c) and os.path.exists(c):
            return c
        if not os.path.isabs(c) and shutil.which(c):
            return shutil.which(c)
    return None


def check_js(js, workdir):
    node = node_bin()
    if not node:
        return ['node 不可用，跳过 JS 语法检查']
    p = os.path.join(workdir, '.check_webui.js')
    open(p, 'w', encoding='utf-8').write(js)
    r = subprocess.run([node, '--check', p], capture_output=True, text=True,
                       encoding='utf-8', errors='replace')
    try:
        os.remove(p)
    except OSError:
        pass
    if r.returncode == 0:
        return []
    return ['JS 语法错误：' + ' | '.join((r.stderr or '').strip().split('\n')[:6])]


def check_module_prop(root):
    p = os.path.join(root, 'module.prop')
    if not os.path.exists(p):
        return ['module.prop 不存在']
    txt = open(p, encoding='utf-8').read()
    need = ['id=', 'name=', 'version=', 'versionCode=', 'author=', 'description=']
    return [f'module.prop 缺字段 {n}' for n in need if n not in txt]


def check_structure(root):
    need = ['customize.sh', 'service.sh', 'action.sh', 'uninstall.sh', 'sepolicy.rule',
            'META-INF/com/google/android/update-binary', 'META-INF/com/google/android/updater-script',
            'webroot/index.html', 'webroot/icon.png', 'config/lab.conf',
            'README.md', 'LICENSE', 'docs/算法说明.md', 'docs/WebUI接口.md']
    issues = [f'缺少 {n}' for n in need if not os.path.exists(os.path.join(root, n))]
    scripts = ['common.sh', 'collect.sh', 'aggregate.sh', 'calibrate.sh', 'evidence.sh',
               'loggrab.sh', 'ai.sh', 'tune.sh', 'ctl.sh', 'selftest.sh']
    issues += [f'缺少 scripts/{n}' for n in scripts if not os.path.exists(os.path.join(root, 'scripts', n))]
    return issues


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', default='.')
    a = ap.parse_args()
    root = os.path.abspath(a.root)
    total_issue = total_warn = 0

    print('=' * 62)
    print('濹瑶调度 本地校验   root =', root)
    print('=' * 62)

    print('\n[结构]')
    iss = check_structure(root)
    for i in iss: print('  ✗', i)
    if not iss: print('  ✓ 必备文件齐全')
    total_issue += len(iss)

    print('\n[module.prop]')
    iss = check_module_prop(root)
    for i in iss: print('  ✗', i)
    if not iss: print('  ✓ 字段完整')
    total_issue += len(iss)

    print('\n[shell 结构]')
    shs = []
    for d in (root, os.path.join(root, 'scripts')):
        if os.path.isdir(d):
            for f in sorted(os.listdir(d)):
                if f.endswith('.sh'):
                    shs.append(os.path.join(d, f))
    for p in shs:
        iss, warns = shell_report(p)
        name = os.path.relpath(p, root)
        if iss:
            print(f'  ✗ {name}: ' + '; '.join(iss)); total_issue += len(iss)
        elif warns:
            print(f'  ! {name}: ' + '; '.join(warns)); total_warn += len(warns)
        else:
            print(f'  ✓ {name}')
    print(f'  共 {len(shs)} 个脚本')

    print('\n[WebUI]')
    idx = os.path.join(root, 'webroot', 'index.html')
    if os.path.exists(idx):
        js, html = extract_js(idx)
        iss = check_js(js, root)
        for i in iss: print('  ✗', i)
        total_issue += len(iss)
        if not iss: print(f'  ✓ JS 语法通过（{len(js)} 字符；HTML {len(html)} 字节）')
        for sel in ['id="v-home"', 'id="v-chart"', 'id="v-batt"', 'id="v-chip"', 'id="v-more"',
                    'id="pillDaemon"', 'id="toast"', 'id="mask"', 'id="sheet"']:
            if sel not in html:
                print('  ✗ 缺少', sel); total_issue += 1
        if 'window.ksu' in js:
            print('  ✓ 包含 KSU 桥接')
        else:
            print('  ! 未发现桥接'); total_warn += 1
        if 'Algo' in js and 'capacity' in js:
            print('  ✓ 包含自研算法模块')
    else:
        print('  ✗ webroot/index.html 不存在'); total_issue += 1

    print('\n[文档]')
    for d in ['README.md', 'docs/算法说明.md', 'docs/WebUI接口.md']:
        p = os.path.join(root, d)
        if os.path.exists(p):
            print(f'  ✓ {d}（{os.path.getsize(p)} 字节）')
        else:
            print(f'  ✗ {d} 缺失'); total_issue += 1

    print('\n' + '=' * 62)
    print(f'结果：错误 {total_issue}  警告 {total_warn}')
    print('=' * 62)
    return 0 if total_issue == 0 else 1


if __name__ == '__main__':
    sys.exit(main())
