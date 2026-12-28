#!/usr/bin/env python3
# Synthetic verifier: only local temporary fixture paths and exact manifest metadata.
import hashlib,json,os,re,stat,sys
from pathlib import Path
UUID=r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}'
PATH=re.compile(rf'({UUID})/chat/({UUID})/({UUID})\.[a-z0-9]{{1,5}}')
def fail(msg): raise ValueError(msg)
def manifest(name):
    raw=json.loads(Path(name).read_text())
    if not isinstance(raw,list) or len(raw)>10000: fail('manifest')
    result={}
    for x in raw:
        if not isinstance(x,dict) or set(x)!={'bucket','path','user_id','chat_id','bytes','sha256'}: fail('row')
        if x['bucket']!='chat-attachments' or not isinstance(x['path'],str): fail('bucket/path')
        m=PATH.fullmatch(x['path'])
        if not m or m.group(1)!=x['user_id'] or m.group(2)!=x['chat_id']: fail('ownership/path')
        if not isinstance(x['bytes'],int) or isinstance(x['bytes'],bool) or not 1<=x['bytes']<=10485760 or not isinstance(x['sha256'],str) or not re.fullmatch(r'[a-f0-9]{64}',x['sha256']): fail('size/hash')
        if x['path'] in result: fail('duplicate')
        result[x['path']]=x
    return result
def verify(root,rows):
    root=Path(root).resolve(strict=True)
    if not root.is_dir(): fail('root')
    files=set()
    for basedir,dirs,names in os.walk(root,followlinks=False):
        for name in dirs+names:
            p=Path(basedir)/name
            if p.is_symlink(): fail('symlink')
            if name in names:
                if not stat.S_ISREG(p.lstat().st_mode): fail('not file')
                rel=p.relative_to(root).as_posix()
                files.add(rel)
    if files!=set(rows): fail('missing/orphan bytes')
    for rel,x in rows.items():
        p=root/rel
        if not p.resolve(strict=True).is_relative_to(root) or p.is_symlink(): fail('escape')
        if p.stat().st_size!=x['bytes']: fail('size mismatch')
        h=hashlib.sha256()
        with p.open('rb') as f:
            for chunk in iter(lambda:f.read(65536),b''): h.update(chunk)
        if h.hexdigest()!=x['sha256']: fail('hash mismatch')
def journal(name,baseline,expected):
    rows=json.loads(Path(name).read_text())
    if not isinstance(rows,list) or expected<baseline or len(rows)!=expected-baseline: fail('journal gap')
    paths=set()
    for i,r in enumerate(rows,baseline+1):
        if not isinstance(r,dict) or set(r)!={'seq','user_id','chat_id','bucket','path'} or r['seq']!=i or r['bucket']!='chat-attachments': fail('journal shape/gap')
        m=PATH.fullmatch(r['path'])
        if not m or m.group(1)!=r['user_id'] or m.group(2)!=r['chat_id'] or r['path'] in paths: fail('journal owner/path')
        paths.add(r['path'])
    return rows
if __name__=='__main__':
    try:
        if sys.argv[1]=='verify': verify(sys.argv[2],manifest(sys.argv[3]));print('BYTES_MANIFEST_PASS')
        elif sys.argv[1]=='journal': journal(sys.argv[2],int(sys.argv[3]),int(sys.argv[4]));print('DELETION_JOURNAL_COMPLETE_PASS')
        else: fail('mode')
    except (ValueError,OSError,TypeError,KeyError,IndexError) as e:
        print('VERIFY_BLOCKED '+str(e),file=sys.stderr);sys.exit(1)
