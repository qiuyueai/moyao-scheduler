#!/usr/bin/env python3
"""濹瑶调度 APK 构建（无 Gradle，直接用 aapt2 + javac + d8 + apksigner）。

依赖：
  JDK 17          C:\Program Files\Java\jdk-17
  build-tools     _work/apk-tools/bt/android-14
  android.jar     _work/apk-tools/plat/android-34/android.jar

用法：
  python apk/build_apk.py [--clean] [--install]

产物：dist/moyao-scheduler.apk
"""
import argparse
import os
import shutil
import subprocess
import sys
import zipfile

if hasattr(sys.stdout, 'reconfigure'):
    sys.stdout.reconfigure(encoding='utf-8')

JDK = r'C:\Program Files\Java\jdk-17'
BT = r'C:\moyao_tools\bt'
PLATFORM = r'C:\moyao_tools\android.jar'
ADB = r'C:\Users\Administrator\AppData\Local\Temp\~1562360595174230386\platform-tools\adb.exe'

ROOT = r'C:\moyao_apk_build'
APK = ROOT
BUILD = os.path.join(APK, 'build')
DIST = r'C:\Users\Administrator\Downloads\模块\moyao-scheduler\dist'

MIN_SDK = '26'
TARGET_SDK = '34'
PKG = 'com.moyao.scheduler'

KS = os.path.join(APK, 'moyao.keystore')
KS_PASS = 'moyao2024'
KS_ALIAS = 'moyao'


def sh(cmd, cwd=None, env=None, check=True):
    e = os.environ.copy()
    e['PATH'] = JDK + r'\bin;' + BT + ';' + e.get('PATH', '')
    e['JAVA_HOME'] = JDK
    if env:
        e.update(env)
    p = subprocess.run(cmd, cwd=cwd, env=e, shell=isinstance(cmd, str),
                       capture_output=True, text=True, encoding='utf-8', errors='replace')
    if check and p.returncode != 0:
        print('✗ 失败:', cmd if isinstance(cmd, str) else ' '.join(cmd))
        if p.stdout: print('  stdout:', p.stdout[-1500:])
        if p.stderr: print('  stderr:', p.stderr[-1500:])
        sys.exit(1)
    return p


def step(msg):
    print(f'  · {msg}')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--clean', action='store_true')
    ap.add_argument('--install', action='store_true')
    a = ap.parse_args()

    if a.clean and os.path.isdir(BUILD):
        shutil.rmtree(BUILD, ignore_errors=True)
    for d in ('compiled', 'gen', 'classes', 'dex'):
        os.makedirs(os.path.join(BUILD, d), exist_ok=True)
    os.makedirs(os.path.join(BUILD, 'gen', 'com', 'moyao', 'scheduler'), exist_ok=True)
    os.makedirs(DIST, exist_ok=True)

    print('=== 1. 编译资源 (aapt2 compile) ===')
    res_dir = os.path.join(APK, 'res')
    compiled_zip = os.path.join(BUILD, 'compiled.zip')
    step('res/ → compiled.zip')
    sh([os.path.join(BT, 'aapt2.exe'), 'compile', '--dir', res_dir, '-o', compiled_zip])

    print('=== 2. 链接资源 (aapt2 link) ===')
    base_apk = os.path.join(BUILD, 'base.apk')
    gen_dir = os.path.join(BUILD, 'gen')
    step('生成 base.apk + R.java')
    sh([os.path.join(BT, 'aapt2.exe'), 'link',
        '-o', base_apk,
        '-I', PLATFORM,
        '--manifest', os.path.join(APK, 'AndroidManifest.xml'),
        '--java', gen_dir,
        '--min-sdk-version', MIN_SDK,
        '--target-sdk-version', TARGET_SDK,
        '--auto-add-overlay',
        compiled_zip])

    print('=== 3. 编译 Java (javac) ===')
    srcs = []
    for dp, _, fns in os.walk(os.path.join(APK, 'src')):
        for f in fns:
            if f.endswith('.java'):
                srcs.append(os.path.join(dp, f))
    for dp, _, fns in os.walk(gen_dir):
        for f in fns:
            if f.endswith('.java'):
                srcs.append(os.path.join(dp, f))
    step(f'{len(srcs)} 个源文件')
    classes = os.path.join(BUILD, 'classes')
    # JDK 17 移除了 -bootclasspath；用 --release 11 + classpath 指向 android.jar
    sh([os.path.join(JDK, 'bin', 'javac.exe'),
        '--release', '11',
        '-classpath', PLATFORM,
        '-d', classes, '-nowarn', '-encoding', 'UTF-8'] + srcs)

    print('=== 4. 转 dex (d8) ===')
    dex_dir = os.path.join(BUILD, 'dex')
    class_files = []
    for dp, _, fns in os.walk(classes):
        for f in fns:
            if f.endswith('.class'):
                class_files.append(os.path.join(dp, f))
    step(f'{len(class_files)} 个 class')
    # Windows 命令行上限 8191 字符；class 数一多逐个列路径就会超。
    # 先打成 jar 再整体交给 d8，彻底绕开长度限制。
    jar_path = os.path.join(BUILD, 'classes.jar')
    sh([os.path.join(JDK, 'bin', 'jar.exe'), 'cf', jar_path, '-C', classes, '.'])
    step('classes.jar 已生成')
    sh([os.path.join(BT, 'd8.bat'),
        '--lib', PLATFORM,
        '--min-api', MIN_SDK,
        '--output', dex_dir, jar_path])

    print('=== 5. 组装 APK ===')
    dex_file = os.path.join(dex_dir, 'classes.dex')
    if not os.path.isfile(dex_file):
        print('✗ 没有生成 classes.dex'); sys.exit(1)
    unaligned = os.path.join(BUILD, 'unaligned.apk')
    shutil.copy2(base_apk, unaligned)

    # 把 dex 与 assets 写进 zip（保留原有条目）
    assets_dir = os.path.join(APK, 'assets')
    with zipfile.ZipFile(unaligned, 'a', zipfile.ZIP_DEFLATED) as z:
        z.write(dex_file, 'classes.dex')
        step('classes.dex 已写入')
        if os.path.isdir(assets_dir):
            n = 0
            for dp, _, fns in os.walk(assets_dir):
                for f in fns:
                    p = os.path.join(dp, f)
                    rel = os.path.relpath(p, assets_dir).replace(os.sep, '/')
                    z.write(p, 'assets/' + rel)
                    n += 1
            step(f'{n} 个 assets 已写入')

    print('=== 6. 对齐 (zipalign) ===')
    aligned = os.path.join(BUILD, 'aligned.apk')
    sh([os.path.join(BT, 'zipalign.exe'), '-f', '-p', '4', unaligned, aligned])

    print('=== 7. 签名 (apksigner) ===')
    if not os.path.isfile(KS):
        step('生成 keystore')
        sh([os.path.join(JDK, 'bin', 'keytool.exe'),
            '-genkeypair', '-keystore', KS, '-alias', KS_ALIAS,
            '-keyalg', 'RSA', '-keysize', '2048', '-validity', '10000',
            '-storepass', KS_PASS, '-keypass', KS_PASS,
            '-dname', 'CN=Moyao Scheduler, OU=YG, O=Moyao, C=CN'])
    out_apk = os.path.join(BUILD, 'moyao-scheduler.apk')
    sh([os.path.join(BT, 'apksigner.bat'), 'sign',
        '--ks', KS, '--ks-key-alias', KS_ALIAS,
        '--ks-pass', f'pass:{KS_PASS}', '--key-pass', f'pass:{KS_PASS}',
        '--min-sdk-version', MIN_SDK,
        '--out', out_apk, aligned])

    print('=== 8. 验证 ===')
    v = sh([os.path.join(BT, 'apksigner.bat'), 'verify', '--print-certs', out_apk], check=False)
    if v.returncode == 0:
        step('签名校验通过')
        for line in (v.stdout or '').split('\n')[:4]:
            if line.strip(): print('   ', line.strip())
    else:
        print('  ✗ 签名校验失败:', (v.stderr or '')[-400:])

    # 复制到中文 dist（Python 处理编码没问题）
    try:
        os.makedirs(DIST, exist_ok=True)
        final = os.path.join(DIST, 'moyao-scheduler.apk')
        shutil.copy2(out_apk, final)
        out_apk = final
    except Exception as e:
        print('  (复制到 dist 失败，产物留在英文路径):', e)

    size = os.path.getsize(out_apk)
    print(f'\n✓ 构建完成: {out_apk}')
    print(f'  大小: {size/1024:.0f} KB ({size/1024/1024:.2f} MB)')
    with zipfile.ZipFile(out_apk) as z:
        names = z.namelist()
        print(f'  条目: {len(names)}')
        for k in ('AndroidManifest.xml', 'classes.dex', 'resources.arsc'):
            print(f'    {k}: {"✓" if k in names else "✗"}')

    if a.install:
        print('\n=== 安装到设备 ===')
        r = sh([ADB, 'install', '-r', '-d', out_apk], check=False)
        print((r.stdout or '') + (r.stderr or ''))

    return 0


if __name__ == '__main__':
    sys.exit(main())
