"""Build offline Apple Music timing data from the public amll-dev/amll-ttml-db archive."""
import collections, io, json, pathlib, re, sys, tarfile, unicodedata
from xml.etree import ElementTree as ET
from pathlib import Path

def key(s):
    return ''.join(c for c in unicodedata.normalize('NFC',s).lower() if c.isalnum())

def text(e):
    role=e.get('{http://www.w3.org/ns/ttml#metadata}role',e.get('role'))
    if role in ('x-bg','x-translation','x-roman'): return ''
    return (e.text or '')+''.join(text(ch)+(ch.tail or '') for ch in e)

def write(out,name,data):
    info=tarfile.TarInfo('AMLL/'+name)
    info.size=len(data)
    out.addfile(info,io.BytesIO(data))

ids={}
lines=collections.defaultdict(list)
skipped=0
with tarfile.open(sys.argv[1],'r|gz') as files,tarfile.open(sys.argv[2],'w:gz',compresslevel=4) as out:
    for f in files:
        if '/am-lyrics/' not in f.name:
            if ids: break
            continue
        name=Path(f.name).stem
        if not f.isfile() or not f.name.endswith('.ttml') or not name.isdecimal() or f.size>4000000: continue
        data=files.extractfile(f).read()
        if b'<!DOCTYPE' in data: continue
        try: root=ET.fromstring(data)
        except ET.ParseError:
            skipped+=1
            continue
        if not any(s.get('begin') and s.get('end') for s in root.iterfind('.//{*}span')): continue
        code=str(len(ids)+1)
        ids[name]=code
        keys=list(dict.fromkeys(key(text(p)) for p in root.iterfind('.//{*}p') if p.get('begin')))
        for k in [k for k in keys if 3<=len(k)<=140][:24]: lines[k].append(code)
        write(out,code+'.ttml',data)
    if not ids: raise ValueError('Missing am-lyrics')
    idx=json.dumps(dict(ids=ids,lines={k:v for k,v in lines.items() if len(v)<=24}),ensure_ascii=False,separators=(',',':')).encode()
    write(out,'index.json',idx)
print('songs',len(ids),'index bytes',len(idx),'invalid XML',skipped)
for i in ['1468058171','1118757877','41737859']: print(i,ids.get(i))
