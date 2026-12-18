import os, subprocess
import subprocess,re,collections,json
REPO = subprocess.run(['git','rev-parse','--show-toplevel'],cwd=os.path.dirname(os.path.abspath(__file__)),capture_output=True,text=True).stdout.strip()  # the checkout these notes are in
S = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'edits') + '/'  # rm5/data/edits
def run(*a): return subprocess.run(list(a),cwd=REPO,capture_output=True,text=True).stdout
def headers(ref):
    fl=[f for f in run('git','ls-tree','-r','--name-only',ref,'src/game','src/config').split() if f.endswith('.h')]
    decl=collections.defaultdict(list); nss=set()
    for f in fl:
        src=run('git','show',f'{ref}:{f}')
        # namespace tracking (simple): find namespace blocks
        for m in re.finditer(r'namespace\s+([A-Za-z_]\w*)\s*\{',src): nss.add(m.group(1))
        # declarations: crude - statements ending in ; or { containing Name(
        flat=re.sub(r'//[^\n]*','',src); flat=re.sub(r'/\*.*?\*/','',flat,flags=re.S)
        # find namespace for each position
        spans=[]
        for m in re.finditer(r'namespace\s+([A-Za-z_]\w*)\s*\{',flat):
            i=m.end(); d=1
            while i<len(flat) and d>0:
                if flat[i]=='{': d+=1
                elif flat[i]=='}': d-=1
                i+=1
            spans.append((m.start(),i,m.group(1)))
        for m in re.finditer(r'(?:^|[;{}\n])\s*((?:[\w:<>,\*&\s]|\[\[[^\]]*\]\])+?)\b([A-Z][A-Za-z0-9_]*)\s*\(([^;{}]*?)\)\s*(?:const\s*)?(?:noexcept\s*)?[;{]',flat):
            pos=m.start(2)
            ns=[n for a,b,n in spans if a<=pos<b]
            ns=ns[-1] if ns else ''
            sig=' '.join((m.group(1)+' '+m.group(2)+'('+m.group(3)+')').split())
            sig=sig.replace('__cdecl ','')
            decl[(ns,m.group(2))].append(sig)
    return decl,nss
ours,nso=headers('origin/main'); theirs,nst=headers('068ead04')
srcfiles=[l.strip() for l in open(S+'inv-files.txt') if l.strip() and not l.startswith('tests/')]
calls=collections.defaultdict(collections.Counter)
for f in srcfiles:
    src=run('git','show','origin/main:'+f)
    for m in re.finditer(r'\b([A-Za-z_]\w*)::([A-Z]\w*)\s*\(',src):
        ns,fn=m.group(1),m.group(2)
        if (ns,fn) in ours: calls[(ns,fn)][f.split('/')[-1]]+=1
rows=[]
for (ns,fn),c in sorted(calls.items(),key=lambda kv:-sum(kv[1].values())):
    a=sorted(set(ours[(ns,fn)])); b=sorted(set(theirs.get((ns,fn),[])))
    norm=lambda L:[re.sub(r'\b(int16_t|int|int32_t)\s+\w+','INT',x) for x in L]
    if not b: st='GONE'
    elif a==b: st='same'
    else: st='CHANGED'
    rows.append(dict(ns=ns,fn=fn,n=sum(c.values()),files=dict(c),status=st,ours=a,theirs=b))
json.dump(rows,open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '')+'hooks.json','w'),indent=1)
cnt=collections.Counter(r['status'] for r in rows)
print(len(rows),'functions,',sum(r['n'] for r in rows),'calls',dict(cnt))
for r in rows:
    if r['status']!='same':
        print(f"{r['ns']}::{r['fn']} n={r['n']} {r['status']} files={r['files']}")
        print('   ours  :',' | '.join(r['ours'])[:300])
        print('   theirs:',' | '.join(r['theirs'])[:300])
