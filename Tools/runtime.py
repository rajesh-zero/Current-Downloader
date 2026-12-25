"""Assemble a relocatable development runtime from this Mac's installed tools."""
from pathlib import Path
import os, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

target = Path(sys.argv[1]).resolve()
runtime = target/'runtime'
tools = runtime/'bin'
tools.mkdir(parents=True)
base = Path(sys.base_prefix)
shutil.copy2(base/'bin/python3.12', tools/'python')
shutil.copytree(base/'lib/python3.12',runtime/'lib/python3.12',
                ignore=shutil.ignore_patterns('__pycache__','site-packages','test','idlelib','tkinter','ensurepip'))
shutil.copytree(Path(sys.prefix)/'lib/python3.12/site-packages',runtime/'lib/python3.12/site-packages',
                ignore=shutil.ignore_patterns('__pycache__'))
# uv records the build user's absolute install prefix in sysconfig.
# Use a neutral prefix for build-time paths, without editing the host runtime.
for config in (runtime/'lib/python3.12').glob('_sysconfigdata_*.py'):
    if str(base) in config.read_text():
        config.write_text(config.read_text().replace(str(base), '/usr/local'))
for license in base.glob('LICENSE*'):
    if license.is_file():
        shutil.copy2(license,runtime)
# Rewrite references in copies only. Leave system frameworks and Homebrew untouched.
libs = {}
pending = [Path(shutil.which(name)) for name in ('ffmpeg','ffprobe','node')]
def deps(path):
    lines = subprocess.check_output(['otool','-L',path],text=True).splitlines()[1:]
    links = []
    for line in lines:
        dep = line.strip().split(' (compatibility')[0]
        if dep.startswith(('/System/','/usr/lib/')): continue
        leaf = Path(dep).name
        if leaf == path.name: continue
        if dep.startswith('@'):
            child = next((p/leaf for p in (path.resolve().parent, path.resolve().parent.parent/'lib') if (p/leaf).is_file()),None)
            if child is None: raise RuntimeError((path,dep))
        else: child = Path(dep)
        links.append((dep,child))
    return path,links

with ThreadPoolExecutor(max_workers=6) as pool:
    while pending:
        batch, pending = pending, []
        for path,links in pool.map(deps,batch):
            libs[path.name] = (path,links)
            for _,child in links:
                if child.name not in libs and child not in pending and child not in batch:
                    pending.append(child)
def install(entry):
    path,links = entry
    dest = tools/path.name
    shutil.copy2(path,dest)
    dest.chmod(0o755)
    args=[]
    if path.suffix=='.dylib': args += ['-id','@loader_path/'+path.name]
    for link,child in links:
        args += ['-change',link,'@loader_path/'+child.name]
    if args:
        subprocess.run(['install_name_tool',*args,dest],check=True,stderr=subprocess.PIPE)
        subprocess.run(['codesign','--force','-s','-',dest],check=True,stderr=subprocess.PIPE)
with ThreadPoolExecutor(max_workers=5) as pool:
    list(pool.map(install,libs.values()))
for name in ['ffmpeg','ffprobe','node']:
    subprocess.run([tools/name,'-version' if name!='node' else '--version'],check=True,stdout=subprocess.DEVNULL)
subprocess.run([tools/'python','-IB','-c','import requests,yt_dlp,libtorrent,ssl'],check=True)
subprocess.run([tools/"python", "-IB", "Tools/precompile.py"], check=True)
print('Runtime ready', len(libs),'Mach-O files')
