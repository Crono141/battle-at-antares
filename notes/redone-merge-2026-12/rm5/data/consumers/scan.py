import os, subprocess
import subprocess, re, sys, collections, json
REPO = subprocess.run(['git','rev-parse','--show-toplevel'],cwd=os.path.dirname(os.path.abspath(__file__)),capture_output=True,text=True).stdout.strip()  # the checkout these notes are in
S = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'edits') + '/'  # rm5/data/edits
files=[l.strip() for l in open(S+'inv-files.txt') if l.strip()]
files=[f for f in files if not f.startswith('tests/')] + [f for f in files if f.startswith('tests/')]
status={}
for l in open(S+'inv-sym-status2.txt'):
    c,n,st=l.rstrip('\n').split('|',2)
    status[n]=st
sym_re=re.compile(r'MOX::([A-Za-z_]\w*)')
# write detection: after symbol, skip balanced [] and .field / -> chains, then assignment op
def is_write(line,pos):
    i=pos; n=len(line)
    while i<n:
        if line[i]=='[':
            d=0
            while i<n:
                if line[i]=='[': d+=1
                elif line[i]==']':
                    d-=1
                    if d==0: i+=1; break
                i+=1
        elif line[i]=='.' or line.startswith('->',i):
            i+= 1 if line[i]=='.' else 2
            m=re.match(r'\w+',line[i:])
            if not m: break
            i+=m.end()
        else: break
    rest=line[i:].lstrip()
    if re.match(r'(=(?!=)|\+=|-=|\*=|/=|\|=|&=|\^=|<<=|>>=|\+\+|--)',rest): return True
    pre=line[:pos-5].rstrip()
    if pre.endswith('++') or pre.endswith('--'): return True
    # memset/memcpy target
    if re.search(r'(memset|memcpy|std::fill|std::copy)\s*\(\s*&?\s*$',pre): return True
    if re.search(r'&\s*$',pre) and not re.search(r'&&\s*$',pre): return 'ref'
    return False
out={}
for f in files:
    src=subprocess.run(['git','show','origin/main:'+f],cwd=REPO,capture_output=True,text=True).stdout
    d=collections.defaultdict(lambda:[0,0,0,[]])
    for ln,line in enumerate(src.split('\n'),1):
        s=line.strip()
        if s.startswith('//'): continue
        for m in sym_re.finditer(line):
            n=m.group(1); w=is_write(line,m.end())
            e=d[n]; e[0]+=1
            if w is True: e[1]+=1; e[3].append(ln)
            elif w=='ref': e[2]+=1; e[3].append(ln)
    if d: out[f]={k:v for k,v in d.items()}
json.dump(out,open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '')+'perfile.json','w'),indent=0)
for f,d in out.items():
    tot=sum(v[0] for v in d.values())
    parts=[]
    for k,v in sorted(d.items(),key=lambda kv:-kv[1][0]):
        st=status.get(k,'?'); st='yes' if st=='yes' else ('chg' if st.startswith('CHANGED') else ('GONE' if st=='GONE' else 'fn'))
        w=f" W{v[1]}" if v[1] else ''
        r=f" &{v[2]}" if v[2] else ''
        parts.append(f"{k}({v[0]}{w}{r},{st})")
    print(f"{f}\t{tot}\t"+' '.join(parts))
