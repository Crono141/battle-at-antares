import os, subprocess
import subprocess,re,collections
REPO = subprocess.run(['git','rev-parse','--show-toplevel'],cwd=os.path.dirname(os.path.abspath(__file__)),capture_output=True,text=True).stdout.strip()  # the checkout these notes are in
def show(f): return subprocess.run(['git','show','origin/main:'+f],cwd=REPO,capture_output=True,text=True).stdout
files=subprocess.run(['git','ls-tree','-r','--name-only','origin/main','src/antares'],cwd=REPO,capture_output=True,text=True).stdout.split()
files=[f for f in files if f.endswith('.cpp')]
srcs={f:show(f) for f in files}
# function bodies
funcs={}
for f,s in srcs.items():
    for m in re.finditer(r'\n\s*(?:static\s+)?(?:void|bool|std::string|int16_t|int32_t|int|s_out)\s+([A-Z][A-Za-z_0-9]*)\s*\(([^)]*)\)\s*(?:const\s*)?\{',s):
        name=m.group(1); i=m.end(); d=1
        while i<len(s) and d>0:
            if s[i]=='{': d+=1
            elif s[i]=='}': d-=1
            i+=1
        line=s[:m.start()].count('\n')+2
        funcs.setdefault(name,[]).append((f,line,s[m.start():i]))
IDX=re.compile(r'^(star|planet|colony|ship|fleet|leader|player|owner|id|node|icon|from|to|governor|officer|label_owner|stack|destination|target|item|colonies|ships|players|planets|stars|leaders|victim|attacker|defender|race|slot|conv|peer|seat|winner|ally|spy_on|captain|home)$|_(star|planet|colony|ship|player|leader|owner|id)s?$|^(star|planet|colony|ship|player|leader|owner)_')
def calls(body):
    return set(re.findall(r'\b([A-Z][A-Za-z_0-9]+)\s*\(',body))
def collect(name,depth=0,seen=None):
    seen=seen or set()
    if name in seen or name not in funcs or depth>2: return set(),set()
    seen.add(name)
    a=set();o=set()
    for f,l,b in funcs[name]:
        a|=set(re.findall(r'args\.(?:Int|Int_List|Get|Has|Str)\("([a-z_0-9]+)"',b))
        o|=set(re.findall(r'\.(?:Int|Int_List|Add_List|Add_Object|Bool|Str|Num|Obj|Raw)\("([a-z_0-9]+)"',b))
        for c in calls(b):
            if c in funcs and c!=name:
                a2,o2=collect(c,depth+1,seen); a|=a2; o|=o2
    return a,o
for l in open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'verbs_all.txt')):
    loc,verb,kind,fn=l.rstrip('\n').split('|')
    if fn in funcs:
        a,o=collect(fn)
        fl=funcs[fn][0]
        ai=sorted(x for x in a if IDX.search(x)); oi=sorted(x for x in o if IDX.search(x))
        print(f"{verb}|{kind}|{loc}|{fn}@{fl[0].split('/')[-1]}:{fl[1]}|args:{','.join(sorted(a))}|idx_args:{','.join(ai)}|idx_out:{','.join(oi)}")
    else:
        print(f"{verb}|{kind}|{loc}|{fn}?|||")
