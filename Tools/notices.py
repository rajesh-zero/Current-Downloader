"""Inventory the staged runtime. Collect notices without adding local installation paths."""
from pathlib import Path
from importlib.metadata import distributions
import shutil, subprocess, sys, json

root=Path(sys.argv[1])
runtime=root/'runtime'
notices=root/'ThirdParty'
notices.mkdir(exist_ok=True)
index={'python':[], 'native':[], 'unresolved':[]}
for dist in sorted(distributions(path=[str(runtime/'lib/python3.12/site-packages')]),key=lambda d:d.name):
    meta=dist.metadata
    licenses=[str(name) for name in dist.files or [] if '.dist-info/' in str(name)
              and any(token in name.name.upper() for token in ('COPYING','LICENSE','NOTICE'))]
    # Upstream v2.1.3 LICENSE from https://github.com/arvidn/libtorrent, absent in the wheel.
    if dist.name == 'libtorrent' and dist.version == '2.1.3' and not licenses:
        file = Path(__file__).parent/'Notices/libtorrent-2.1.3.LICENSE'
        shutil.copy2(file,notices/file.name)
        licenses.append(file.name)
    index['python'].append(dict(name=dist.name,version=dist.version,
        declared=meta.get('License-Expression') or meta.get('License') or 'Review required', notices=licenses))

def collect(directory, name):
    names=[]
    for file in directory.iterdir():
        if file.is_file() and file.name.upper().startswith(('LICENSE','LICENCE','COPYING','NOTICE','COPYRIGHT')):
            target=notices/name/file.name
            target.parent.mkdir(exist_ok=True)
            shutil.copy2(file,target)
            names.append(file.name)
    return sorted(names)

packages={}
for binary in sorted((runtime/'bin').iterdir()):
    if binary.name=='python':
        continue
    location=shutil.which(binary.name) if binary.name in ('ffmpeg','ffprobe','node') else '/opt/homebrew/lib/'+binary.name
    source=Path(location).resolve()
    if not source.exists():
        for formula in ['icu4c','libffi','sqlite']:
            candidate = Path('/opt/homebrew/opt')/formula/'lib'/binary.name
            if candidate.is_file():
                source = candidate.resolve()
                break
    if not source.exists() or 'Cellar' not in source.parts:
        index['unresolved'].append(binary.name)
        continue
    base=Path(*source.parts[:source.parts.index('Cellar')+3])
    packages.setdefault(base,[]).append(binary.name)
for base, files in sorted(packages.items()):
    order=base.parent.name
    index['native'].append(dict(name=order,version=base.name,files=files,notices=collect(base,order) or (['https://www.sqlite.org/copyright.html'] if order=='sqlite' else [])))
collect(runtime,'Python')
index['ffmpeg']=subprocess.check_output([runtime/'bin/ffmpeg','-L'],stderr=subprocess.DEVNULL,text=True)
(notices/'Inventory.json').write_text(json.dumps(index,indent=2)+'\n')
print(len(index['python']),'Python distributions,',len(packages),'native packages,',len(index['unresolved']),'unresolved binaries')
