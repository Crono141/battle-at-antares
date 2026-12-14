import os, subprocess
import subprocess,re,json,collections
REPO = subprocess.run(['git','rev-parse','--show-toplevel'],cwd=os.path.dirname(os.path.abspath(__file__)),capture_output=True,text=True).stdout.strip()  # the checkout these notes are in
S = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'edits') + '/'  # rm5/data/edits
structs=json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '')+'structs.json'))
def show(f): return subprocess.run(['git','show','origin/main:'+f],cwd=REPO,capture_output=True,text=True).stdout
files=[l.strip() for l in open(S+'inv-files.txt') if l.strip() and not l.startswith('tests/')]
symtype={'colony':'s_colony','ship':'s_ship_data','planet':'s_planet_data','star':'s_star_data','player':'s_player','leaders':'s_leader_data','ship_node':'s_ship_node'}
types=list(structs.keys())
acc=collections.defaultdict(lambda:collections.defaultdict(list))  # type->field->[file:line]
for f in files:
    src=show(f); lines=src.split('\n')
    # variable bindings
    binds={}
    for m in re.finditer(r'\b(?:const\s+)?(s_colony|s_ship_data|s_planet_data|s_star_data|s_player|s_leader_data|s_ship_design|s_ship_node)\s*[&*]\s*(?:const\s+)?([a-z_]\w*)',src):
        binds.setdefault(m.group(2),set()).add(m.group(1))
    for m in re.finditer(r'\bauto\s*[&*]\s*([a-z_]\w*)\s*=\s*(?:&\s*)?MOX::(colony|ship|planet|star|player|leaders)\[',src):
        binds.setdefault(m.group(1),set()).add(symtype[m.group(2)])
    for ln,line in enumerate(lines,1):
        if line.strip().startswith('//'): continue
        for m in re.finditer(r'MOX::(colony|ship|planet|star|player|leaders|ship_node)\[(?:[^\[\]]|\[[^\]]*\])*\]\s*(?:\.|->)\s*([a-z_]\w*)(?:\s*\.\s*([a-z_]\w*))?',line):
            t=symtype[m.group(1)]; acc[t][m.group(2)].append(f'{f.split("/")[-1]}:{ln}')
            if m.group(2)=='d' and m.group(3): acc['s_ship_design'][m.group(3)].append(f'{f.split("/")[-1]}:{ln}')
        for m in re.finditer(r'\b([a-z_]\w*)\s*(?:\.|->)\s*([a-z_]\w*)(?:\s*\.\s*([a-z_]\w*))?',line):
            v=m.group(1)
            if v in binds:
                for t in binds[v]:
                    flds=structs[t]['origin/main'] or {}
                    if m.group(2) in flds:
                        acc[t][m.group(2)].append(f'{f.split("/")[-1]}:{ln}')
                        if t=='s_ship_data' and m.group(2)=='d' and m.group(3): acc['s_ship_design'][m.group(3)].append(f'{f.split("/")[-1]}:{ln}')
out={}
for t,d in acc.items():
    a=structs[t]['origin/main'] or {}; b=structs[t]['068ead04'] or {}
    rows=[]
    for k,locs in sorted(d.items()):
        if k not in a: continue
        st='same' if k in b and a[k]==b[k] else ('GONE' if k not in b else f'CHG {a[k]} -> {b[k]}')
        files=collections.Counter(x.split(':')[0] for x in locs)
        rows.append((k,len(locs),st,locs[0],dict(files)))
    out[t]=rows
json.dump(out,open(os.path.join(os.path.dirname(os.path.abspath(__file__)), '')+'fields.json','w'),indent=1)
for t,rows in out.items():
    print('##',t,len(rows),'fields')
    for k,n,st,first,files in rows:
        if st!='same': print(f'  {k} n={n} {st} first={first} files={files}')
    print('  same:',', '.join(f'{k}({n})' for k,n,st,_,_ in rows if st=='same'))
