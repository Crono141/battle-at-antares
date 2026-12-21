import os, subprocess
import subprocess,re,json
REPO = subprocess.run(['git','rev-parse','--show-toplevel'],cwd=os.path.dirname(os.path.abspath(__file__)),capture_output=True,text=True).stdout.strip()  # the checkout these notes are in
def show(ref,f): return subprocess.run(['git','show',f'{ref}:{f}'],cwd=REPO,capture_output=True,text=True).stdout
def parse(src,name):
    m=re.search(r'\nstruct '+name+r'\s*\{',src)
    if not m: return None
    i=m.end(); d=1; start=i
    while d>0:
        if src[i]=='{': d+=1
        elif src[i]=='}': d-=1
        i+=1
    body=src[start:i-1]
    body=re.sub(r'//[^\n]*','',body); body=re.sub(r'/\*.*?\*/','',body,flags=re.S)
    # remove nested function bodies
    out={}
    depth=0; buf=''
    for ch in body:
        if ch=='{': depth+=1; 
        if depth==0: buf+=ch
        if ch=='}': depth-=1; buf+=';' if depth==0 else ''
    for stmt in buf.split(';'):
        s=' '.join(stmt.split())
        if not s or '(' in s and not re.search(r'\[\w*\(',s): 
            if '(' in s and 'operator' not in s and not s.startswith('union') : pass
            continue
        s=re.sub(r'=.*$','',s).strip()
        mm=re.match(r'(.*?)\b([A-Za-z_]\w*)\s*((?:\[[^\]]*\])*)\s*(?::\s*\d+)?$',s)
        if mm and mm.group(1).strip():
            out[mm.group(2)]=(mm.group(1).strip()+' '+mm.group(3)).strip()
    return out
res={}
for ref,files in [('origin/main',{'s_colony':'src/game/orion2.h','s_leader_data':'src/game/orion2.h','s_ship_design':'src/game/orion2.h','s_player':'src/game/orion2.h','s_planet_data':'src/game/orion2.h','s_ship_data':'src/game/orion2.h','s_ship_node':'src/game/orion2.h','s_star_data':'src/game/orion2.h'}),
                  ('068ead04',{'s_colony':'src/game/colony_data.h','s_leader_data':'src/game/leader_data.h','s_ship_design':'src/game/ship_data.h','s_player':'src/game/player_data.h','s_planet_data':'src/game/planet_data.h','s_ship_data':'src/game/ship_data.h','s_ship_node':'src/game/orion2.h','s_star_data':'src/game/star_data.h'})]:
    cache={}
    for st,f in files.items():
        if f not in cache: cache[f]=show(ref,f)
        res.setdefault(st,{})[ref]=parse(cache[f],st)
json.dump(res,open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'structs.json'),'w'),indent=1)
for st,d in res.items():
    a=d['origin/main'] or {}; b=d['068ead04'] or {}
    print(st, len(a), len(b))
    for k in a:
        if k not in b: print('   GONE', k, a[k])
        elif a[k]!=b[k]: print('   CHG ', k, a[k],'->',b[k])
    for k in b:
        if k not in a: print('   NEW ', k, b[k])
