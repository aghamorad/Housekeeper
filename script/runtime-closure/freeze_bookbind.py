#!/usr/bin/env python3
"""Reviewed-source portable rebuild control. No download/install into the system.
Requires local, exact locked inputs and an explicit new private-workbench path.
This projection has not yet been executed as a full portable rebuild.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import tarfile
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[2]
ARCHES = ('arm64', 'x86_64')
EXCLUDES = ('lzma', '_lzma', 'compression.lzma',
            'compression.zstd', 'compression.zstd._zstdfile', '_zstd')
NATIVE_FFMPEG = {
    'ffmpeg': '0703b004c4ec257d7973f135d096366e13cd2c3b7951c2fc7bf83369b186a251',
    'ffprobe': '0190a0c29ecf8c98aa6b1ba2c690787384db3e5057ae84b146469b1d20362f19',
}
NATIVE_NOTICES = ('OpenSSL-3.5.10-LICENSE.txt', 'OpenSSL-3.5.10-AUTHORS.md',
                  'Expat-2.11.0-COPYING.txt', 'mpdecimal-4.0.1-COPYRIGHT.txt',
                  'HACL-KaRaMeL-header-license-1.txt', 'HACL-KaRaMeL-header-license-2.txt',
                  'HACL-KaRaMeL-header-license-3.txt', 'FFmpeg-LGPL-2.1.txt',
                  'FFmpeg-IJG-ACKNOWLEDGEMENT.md', 'FFmpeg-IJG-jfdctfst-header.txt',
                  'FFmpeg-IJG-jfdctint-template-header.txt', 'FFmpeg-IJG-jrevdct-header.txt')
def check(ok, msg):
    if not ok: raise RuntimeError(msg)
def sha(path):
    d = hashlib.sha256()
    with Path(path).open('rb') as f:
        for b in iter(lambda: f.read(1024*1024), b''): d.update(b)
    return d.hexdigest()
def exact(path, digest):
    check(not path.is_symlink() and path.is_file() and sha(path)==digest,
          'input hash mismatch or unsafe path: '+path.name)
def stage_file(src, dest, digest=None):
    if digest is not None: exact(src, digest)
    else: check(src.is_file() and not src.is_symlink(), 'unsafe source: '+src.name)
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dest)
    if digest is not None: exact(dest, digest)

def main():
    a=argparse.ArgumentParser(description=__doc__)
    a.add_argument('--inputs',type=Path,required=True,help='verified source attachment extracted to a directory')
    a.add_argument('--python-pkg',type=Path,required=True,help='exact official Python package, retrieved separately')
    a.add_argument('--ffmpeg-bin',type=Path,required=True,help='exact verified paired source-built FFmpeg binaries')
    a.add_argument('--work',type=Path,required=True,help='new non-existent private work directory')
    a.add_argument('--execute-reviewed-local-build',action='store_true',required=True)
    args=a.parse_args()
    lock=json.loads((ROOT/'docs/runtime-dependency-lock.json').read_text())['bookbind']
    check(sys.platform=='darwin','macOS/native toolchain required')
    check(not args.work.exists() and not args.work.is_symlink(),'work must not exist')
    work=args.work.parent.resolve(strict=True)/args.work.name
    check(work.name not in ('.','..'),'invalid work path')
    for p in (args.inputs,args.python_pkg,args.ffmpeg_bin):
        check(not p.is_symlink(),'symlink input root refused')
    source=args.inputs.resolve(strict=True); pkg=args.python_pkg.resolve(strict=True)
    ff=args.ffmpeg_bin.resolve(strict=True)
    subprocess.run(['/usr/bin/python3','-B',str(ROOT/'script/runtime-closure/rebuild_plan.py'),
                    '--check-inputs',str(source)],check=True)
    exact(pkg,lock['python']['official_installer_sha256'])
    for n,h in NATIVE_FFMPEG.items(): exact(ff/n,h)
    work.mkdir(mode=0o700)
    for n in ('receipts','tmp','cache','sandbox-home','wheels','input','controls','notice-input'):
        (work/n).mkdir(mode=0o700)
    stage_file(pkg,work/'input'/pkg.name,lock['python']['official_installer_sha256'])
    pkg=work/'input'/pkg.name
    for p in lock['packages']:
        w=p['wheel']; stage_file(source/'upstream/python/wheels'/w['filename'],work/'wheels'/w['filename'],w['sha256'])
        sd=p['sdist']; stage_file(source/'upstream/python/sources'/sd['filename'],work/'sources'/sd['filename'],sd['sha256'])
    for name,h in lock['exact_embedded_source_sha256'].items():
        stage_file(ROOT/'Runtime/Bookbind'/name,work/'Runtime/Bookbind'/name,h)
    check(set(lock['exact_embedded_source_sha256'])=={'app.py','bookbind_cli.py','static/index.html','static/icon.png'},'unexpected Bookbind source map')
    for n in ('prepare_bookbind_python.py','bookbind_runtime_manifest.py','verify_universal_bundle.py'):
        stage_file(ROOT/'script'/n,work/'controls'/n)
    for n in NATIVE_NOTICES:
        stage_file(ROOT/'docs/dependency-notices'/n,work/'notice-input'/n)
    for n,h in NATIVE_FFMPEG.items():stage_file(ff/n,work/'input'/n,h)
    inputs=work/'requirements-hashes.txt'
    inputs.write_text(''.join(f"{p['name']}=={p['version']} --hash=sha256:{p['wheel']['sha256']}\n" for p in lock['packages']))
    # Only the fresh workbench is writable, network disabled; source/work inputs copied in before sandbox.
    # Do not read the user's home outside this workbench; no Keychain/system modifications.
    home=Path.home().resolve()
    quote=lambda p: json.dumps(str(p))
    sb=work/'private-fs-no-network.sb'
    sb.write_text(f'(version 1)\n(allow default)\n(deny network*)\n'
                  f'(deny file-read* (subpath {quote(home)}))\n'
                  f'(allow file-read* (subpath {quote(work)}))\n'
                  f'(allow file-read-metadata (literal {quote(home)}))\n'
                  f'(deny file-write*)\n(allow file-write* (subpath {quote(work)}))\n'
                  f'(allow file-write* (literal "/dev/null"))\n')
    env={'PATH':'/usr/bin:/bin:/usr/sbin:/sbin','HOME':str(work/'sandbox-home'),
         'TMPDIR':str(work/'tmp'),'XDG_CACHE_HOME':str(work/'cache'),'PIP_CONFIG_FILE':'/dev/null',
         'PIP_DISABLE_PIP_VERSION_CHECK':'1','PIP_NO_INDEX':'1','PYTHONDONTWRITEBYTECODE':'1',
         'PYTHONNOUSERSITE':'1','OPENBLAS_NUM_THREADS':'2','OMP_NUM_THREADS':'2',
         'VECLIB_MAXIMUM_THREADS':'2','MKL_NUM_THREADS':'2','NO_PROXY':'localhost,127.0.0.1',
         'no_proxy':'localhost,127.0.0.1','LC_ALL':'C'}
    def run(argv, label, pythonhome=False, sandbox=True):
        e=dict(env)
        if pythonhome:e['PYTHONHOME']=str(pyroot)
        cmd=(['/usr/bin/sandbox-exec','-f',str(sb)] if sandbox else [])+list(map(str,argv))
        with (work/'receipts'/f'{label}.log').open('wb') as log:
            subprocess.run(cmd,cwd=work,env=e,stdout=log,stderr=subprocess.STDOUT,check=True)
    # Exact Apple-signed package byte identity is pinned. Recheck publisher. No installer/system writes.
    run(['/usr/sbin/pkgutil','--check-signature',pkg],'pkg-signature')
    check('Developer ID Installer: Python Software Foundation (BMM5U3QVKW)' in
          (work/'receipts/pkg-signature.log').read_text(),'unexpected official package signer')
    run(['/usr/sbin/pkgutil','--expand-full',pkg,work/'python-pkg'],'pkg-expand')
    framework=work/'frameworks/Python.framework'
    framework.parent.mkdir()
    run(['/usr/bin/ditto',work/'python-pkg/Python_Framework.pkg/Payload',framework],'framework-copy')
    pyroot=framework/'Versions/3.15'; py=pyroot/'bin/python3.15'
    check(py.is_file() and os.access(py, os.X_OK),'extracted Python absent')
    run(['/usr/bin/python3','-B',work/'controls/prepare_bookbind_python.py',pyroot],'relocate')
    run([py,'-s','-B','-c','import sys; assert sys.version_info[:3]==(3,15,3)'],'python-version',True)
    run(['/usr/bin/nice','-n','15',py,'-m','ensurepip'],'ensurepip',True)
    run(['/usr/bin/nice','-n','15',py,'-m','pip','install','--no-index','--find-links',work/'wheels',
         '--require-hashes','--no-deps','--only-binary=:all','--disable-pip-version-check','-r',inputs],
        'pip-install',True)
    run([py,'-m','pip','check'],'pip-check',True)
    versions={p['name']:p['version'] for p in lock['packages']}
    for arch in ARCHES:
        run(['/usr/bin/arch','-'+arch,py,'-B','-c',
             'import importlib.metadata as m,PyInstaller,mutagen,certifi,platform,ssl; '
             f'assert platform.machine()=={arch!r}; assert all(m.version(k)==v for k,v in {versions!r}.items())'],
            'imports-'+arch,True)
    # Check installed bootloaders against both exact official wheel and exact sdist (no source extraction).
    pi=next(p for p in lock['packages'] if p['name']=='pyinstaller')
    expected={}
    with zipfile.ZipFile(work/'wheels'/pi['wheel']['filename']) as z, tarfile.open(work/'sources'/pi['sdist']['filename']) as t:
        for n in z.namelist():
            if '/bootloader/Darwin-64bit/' not in n or Path(n).name not in ('run','run_d','runw','runw_d'):continue
            matches=[m for m in t.getmembers() if m.name.endswith('/'+n) and m.isreg()]
            check(len(matches)==1,'official source bootloader absent or ambiguous')
            b=z.read(n); check(t.extractfile(matches[0]).read()==b,'wheel/source bootloader mismatch')
            expected[n]=hashlib.sha256(b).hexdigest()
    check(len(expected)==4,'expected four native macOS bootloaders')
    run([py,'-B','-c','import hashlib,pathlib,subprocess,PyInstaller; '
         f'expected={expected!r}; root=pathlib.Path(PyInstaller.__file__).parent; '
         'assert all(hashlib.sha256((root/pathlib.Path(*pathlib.PurePosixPath(k).parts[1:])).read_bytes()).hexdigest()==v and '
         "set(subprocess.check_output(['/usr/bin/lipo','-archs',str(root/pathlib.Path(*pathlib.PurePosixPath(k).parts[1:]))],text=True).split())=={'arm64','x86_64'} for k,v in expected.items())"],
        'installed-bootloaders',True)
    for n in ('freeze-dist','freeze-work','freeze-spec','out','verified'):(work/n).mkdir()
    argv=[py,'-m','PyInstaller','--target-arch','universal2','--onedir','--name','BookbindServer',
          '--distpath',work/'freeze-dist','--workpath',work/'freeze-work','--specpath',work/'freeze-spec',
          '--collect-submodules','mutagen','--collect-data','certifi']
    for name in EXCLUDES: argv+=['--exclude-module',name]
    argv+=['--add-data',str(work/'Runtime/Bookbind/static')+':static',work/'Runtime/Bookbind/app.py']
    run(['/usr/bin/nice','-n','15',*argv],'pyinstaller',True)
    raw=work/'out/bin'
    run(['/usr/bin/ditto',work/'freeze-dist/BookbindServer',raw],'frozen-copy')
    check((raw/'BookbindServer').is_file() and (raw/'_internal').is_dir(),'frozen engine missing')
    for n,h in NATIVE_FFMPEG.items():
        stage_file(work/'input'/n,raw/n,h)
        run(['/usr/bin/codesign','--verify','--strict',raw/n],'ff-signature-'+n)
    licenses=raw/'licenses'; licenses.mkdir()
    stage_file(pyroot/'lib/python3.15/LICENSE.txt',licenses/'CPython.txt')
    for p in lock['packages']:
        out=licenses/p['name']; out.mkdir()
        with zipfile.ZipFile(work/'wheels'/p['wheel']['filename']) as z:
            names=[n for n in z.namelist() if not n.endswith('/') and '.dist-info/' in n and
                   (any(x in Path(n).name.upper() for x in ('LICENSE','COPYING','NOTICE')) or
                    'licenses' in Path(n).parts)]
            check(names,'no notices in exact wheel: '+p['name'])
            for i,n in enumerate(sorted(names)):
                (out/(f'{i:02}-'+Path(n).name)).write_bytes(z.read(n))
    for n in NATIVE_NOTICES:stage_file(work/'notice-input'/n,licenses/n)
    for n in NATIVE_FFMPEG:
        for arch in ARCHES:
            run(['/usr/bin/arch','-'+arch,raw/n,'-L'],f'{n}-{arch}-license')
            stage_file(work/'receipts'/f'{n}-{arch}-license.log',licenses/f'{n}-{arch}.txt')
    run(['/usr/bin/python3','-B',work/'controls/bookbind_runtime_manifest.py','write',
         work/'Runtime/Bookbind',raw/'runtime-manifest.json'],'source-manifest')
    run(['/usr/bin/python3','-B',work/'controls/verify_universal_bundle.py',raw],'raw-inventory')
    verified=work/'verified/bin'
    run(['/usr/bin/ditto',raw,verified],'verified-copy')
    f=verified/'_internal/Python.framework'; main=f/'Versions/3.15/Python'
    check(main.is_file() and (f/'Versions/3.15/Resources/Info.plist').is_file(),'unexpected nested framework')
    for n,target in (('Versions/Current','3.15'),('Python','Versions/Current/Python'),('Resources','Versions/Current/Resources')):
        check((f/n).is_symlink() and os.readlink(f/n)==target,'unexpected framework symlink')
    repaired=False
    before=subprocess.run(['/usr/bin/codesign','--verify','--strict','--verbose=4',str(f)],
                          cwd=work,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    (work/'receipts/framework-before-verify.log').write_text(before.stdout)
    if before.returncode:
        check('code has no resources but signature indicates they must be present' in before.stdout
              and not (f/'Versions/3.15/_CodeSignature').exists(),'unreviewed framework signing failure')
        run(['/usr/bin/nice','-n','15','/usr/bin/codesign','--force','--sign','-','--timestamp=none',f],
            'framework-seal')
        repaired=True
    for label,p in (('framework-bundle',f),('framework-binary',main)):
        run(['/usr/bin/codesign','--verify','--strict',p],label)
    run(['/usr/bin/python3','-B',work/'controls/verify_universal_bundle.py',verified],'verified-inventory')
    run(['/usr/bin/python3','-B',work/'controls/bookbind_runtime_manifest.py','verify',
         work/'Runtime/Bookbind',verified/'runtime-manifest.json'],'verified-manifest')
    def inventory(root):
        items={}
        for path in sorted(root.rglob('*')):
            n=path.relative_to(root).as_posix()
            if path.is_symlink():
                check(path.resolve(strict=True).is_relative_to(root.resolve()),'unsafe runtime symlink: '+n)
                items[n]=('symlink',os.readlink(path))
            elif path.is_file():items[n]=('file',sha(path))
        return items
    ai,bi=inventory(raw),inventory(verified)
    check(not set(ai)-set(bi),'unexpected missing file after seal')
    added=set(bi)-set(ai); changed={n for n in set(ai)&set(bi) if ai[n]!=bi[n]}
    check(added==({'_internal/Python.framework/Versions/3.15/_CodeSignature/CodeResources'} if repaired else set())
          and changed==({'_internal/Python.framework/Versions/3.15/Python'} if repaired else set()),
          'unexpected frozen-output mutation')
    (work/'receipts/output-delta.json').write_text(json.dumps({'added':sorted(added),'changed':sorted(changed),'removed':[],'repaired':repaired},indent=2)+'\n')
    stage_file(ROOT/'script/runtime-closure/verify_bookbind_optional_codec_closure.py',work/'controls/verify_bookbind_optional_codec_closure.py')
    run([py,'-B',work/'controls/verify_bookbind_optional_codec_closure.py',verified,
         work/'receipts/optional-codec-closure.json'],'actual-codec-closure',True)
    # No release-ready marker: component native versions, no-network bootstrap,
    # source CLI and frozen HTTP gates are separate.
    print('Private build candidate only:',verified)
    print('HOLD: run the independent archive/loader closure and native functional validation; no release clearance.')

if __name__=='__main__':
    try: main()
    except (RuntimeError, ValueError, KeyError, OSError, subprocess.CalledProcessError) as e:
        print('HOLD:',e,file=sys.stderr);sys.exit(78)
