#!/usr/bin/env python3
"""Actual frozen archive and native-loader closure gate; run in isolated verified Python/PyInstaller.
No old binaries are needed and no candidate files are modified. Produces a path-relative receipt.
"""
import hashlib,json,re,subprocess,sys,zipfile
from pathlib import Path
from PyInstaller.archive.readers import CArchiveReader
ARCH=( 'arm64', 'x86_64')
MAGIC={0xFEEDFACE,0xCEFAEDFE,0xFEEDFACF,0xCFFAEDFE,0xCAFEBABE,0xBEBAFECA,0xCAFEBABF,0xBFBAFECA}
def check(ok,msg):
    if not ok: raise RuntimeError(msg)
def prohibited(name):
    parts=name.casefold().replace('\\','/').split('/')
    return any(re.match(r'^(?:_?lzma|_?zstd|liblzma|libxz|libzstd)(?:[.]|$)',p) or
               p.startswith(('compression.lzma.','compression.zstd.')) or
               p in ('compression.lzma','compression.zstd') for p in parts)
def sha(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''): h.update(b)
    return h.hexdigest()
def main(runtime,receipt):
    runtime=runtime.resolve(strict=True);exe=runtime/'BookbindServer'
    package=CArchiveReader(str(exe))
    names=sorted(package.toc)
    check('app' in names,'entry missing')
    nested=[n for n in names if n.casefold().endswith('.pyz')]
    check(len(nested)==1,'unexpected PYZ inventory')
    pyz=sorted(package.open_embedded_archive(nested[0]).toc)
    check(not any(prohibited(n) for n in names+pyz),'forbidden compressed archive member')
    check({'mutagen','certifi','http.server','ssl','json'}<=set(pyz),'required app module missing')
    native=[];zips={}
    for p in sorted(runtime.rglob('*')):
        n=p.relative_to(runtime).as_posix()
        check(not prohibited(n),'forbidden runtime path: '+n)
        if p.is_symlink():
            check(p.resolve(strict=True).is_relative_to(runtime),'runtime symlink escapes root')
            continue
        if not p.is_file():continue
        if p.suffix=='.zip':
            with zipfile.ZipFile(p) as z:
                rows=z.infolist()
                check(not any(prohibited(r.filename) or r.compress_type in (14,20,93) for r in rows),
                      'forbidden base ZIP item/method')
                check(z.testzip() is None,'damaged base archive')
                zips[n]={'entries':len(rows),'methods':sorted({r.compress_type for r in rows})}
        with p.open('rb') as f: magic=f.read(4)
        if len(magic)!=4 or int.from_bytes(magic,'big') not in MAGIC:continue
        check(set(subprocess.check_output(['/usr/bin/lipo','-archs',str(p)],text=True).split())==set(ARCH),
              'native not universal2: '+n)
        subprocess.run(['/usr/bin/codesign','--verify','--strict',str(p)],check=True)
        loads={}
        for arch in ARCH:
            lines=subprocess.check_output(['/usr/bin/otool','-arch',arch,'-L',str(p)],text=True)
            dependencies=[line.strip().split(' (compatibility version')[0] for line in lines.splitlines()[1:] if line.startswith('\t')]
            check(not any(prohibited(v) for v in dependencies),'forbidden native library: '+n)
            loads[arch]=dependencies
        native.append({'path':n,'sha256':sha(p),'loads':loads})
    check(native and '_internal/base_library.zip' in zips,'incomplete runtime closure')
    receipt.write_text(json.dumps({'scope':'actual CArchive/PYZ/ZIP/files/native loader closure only; no runtime behavior or release clearance','executable_sha256':sha(exe),'carchive_entries':names,'pyz_entries':pyz,'native_files':native,'zip_inventory':zips,'lzma_xz_zstd_absence':True},indent=2)+'\n')
if __name__=='__main__':
    if len(sys.argv)!=3:raise SystemExit('usage: verify_bookbind_optional_codec_closure.py runtime receipt.json')
    main(Path(sys.argv[1]),Path(sys.argv[2]))
