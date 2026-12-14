#!/usr/bin/env python3
import os, subprocess
"""Per-file inventory: our hunks (BASE->OURS) vs SR hunks (BASE->SR), by function."""
import json, re, subprocess, sys

REPO = subprocess.run(['git','rev-parse','--show-toplevel'],cwd=os.path.dirname(os.path.abspath(__file__)),capture_output=True,text=True).stdout.strip()  # the checkout these notes are in
BASE, OURS, SR = "705247eb", "origin/main", "068ead04"
S = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'edits') + '/'  # rm5/data/edits


def git(*a):
    return subprocess.run(["git", "-C", REPO, *a], capture_output=True, text=True, errors="replace").stdout


def show(ref, path):
    r = subprocess.run(["git", "-C", REPO, "show", f"{ref}:{path}"], capture_output=True, text=True, errors="replace")
    return r.stdout if r.returncode == 0 else None


KW_SKIP = {"if", "for", "while", "switch", "catch", "return", "sizeof", "do", "else"}


def functions(text):
    """Return list of (name, start_line, end_line, sig) for definitions at namespace scope (1-based)."""
    if text is None:
        return []
    out = []
    stack = []  # kinds
    buf = []  # text since last ; { }
    buf_start = 1
    line = 1
    i, n = 0, len(text)
    cur_fn = None
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            buf.append(c)
            i += 1
            continue
        if text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
            continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            line += text.count("\n", i, j)
            i = j
            continue
        if c == "#" and (i == 0 or text[i - 1] == "\n" or text[:i].rsplit("\n", 1)[-1].strip() == ""):
            # preprocessor line (with continuations)
            j = i
            while True:
                k = text.find("\n", j)
                if k < 0:
                    k = n
                    break
                if text[k - 1] == "\\":
                    j = k + 1
                    line += 1
                    continue
                break
            i = k
            continue
        if c in "\"'":
            # raw strings ignored; simple escape handling
            if c == '"' and i > 0 and text[i - 1] == "R":
                m = re.match(r'"([^(]*)\(', text[i:])
                if m:
                    end = text.find(")" + m.group(1) + '"', i)
                    end = n if end < 0 else end + len(m.group(1)) + 2
                    line += text.count("\n", i, end)
                    i = end
                    continue
            j = i + 1
            while j < n and text[j] != c:
                if text[j] == "\\":
                    j += 1
                elif text[j] == "\n":
                    break
                j += 1
            i = j + 1
            continue
        if c == "{":
            head = "".join(buf).strip()
            all_ns = all(k[0] == "ns" for k in stack)
            kind = "other"
            if re.search(r"\bnamespace\b", head) or re.match(r'extern\s+"C"', head):
                kind = "ns"
            elif all_ns and "(" in head and not re.match(r"(class|struct|enum|union)\b", head) and "=" not in head.split("(")[0]:
                pre = head.split("(")[0]
                m = re.search(r"(~?[\w:]+|operator\s*\S+)\s*$", pre)
                if m and m.group(1).split("::")[-1] not in KW_SKIP:
                    kind = "fn"
                    first = next((l for l in head.splitlines() if l.strip()), head)
                    start = line - head.count("\n")
                    cur_fn = [m.group(1), start, None, " ".join(head.split())]
            elif all_ns and re.match(r"(class|struct|enum|union)\b", head):
                kind = "cls"
                m = re.match(r"(?:class|struct|enum(?:\s+class)?|union)\s+(?:\[\[[^\]]*\]\]\s*)?(\w+)", head)
                cur_fn = [("type " + m.group(1)) if m else "type ?", line - head.count("\n"), None, " ".join(head.split())[:120]]
            stack.append((kind, cur_fn if kind in ("fn", "cls") else None))
            stack_kinds = [k for k, _ in stack]
            buf = []
            i += 1
            # normalise stack to kinds for all_ns check
            stack = [(k, f) for k, f in stack]
            # convert for all_ns usage
            continue
        if c == "}":
            if stack:
                kind, f = stack.pop()
                if kind in ("fn", "cls") and f is not None:
                    f[2] = line
                    out.append(tuple(f))
            buf = []
            i += 1
            continue
        if c == ";":
            buf = []
            i += 1
            continue
        buf.append(c)
        i += 1
    return out


# fix all_ns check: stack holds tuples
def _patch():
    pass


def hunks(diff):
    """Parse -U0 diff. Returns list of (old_start, old_len, new_start, new_len, added, removed)."""
    res = []
    cur = None
    for l in diff.splitlines():
        m = re.match(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", l)
        if m:
            os_, ol, ns, nl = int(m[1]), int(m[2] or 1), int(m[3]), int(m[4] or 1)
            cur = [os_, ol, ns, nl, [], []]
            res.append(cur)
        elif cur is not None and l.startswith("+") and not l.startswith("+++"):
            cur[4].append(l[1:])
        elif cur is not None and l.startswith("-") and not l.startswith("---"):
            cur[5].append(l[1:])
    return res


def span(h):
    os_, ol = h[0], h[1]
    if ol == 0:
        return (os_, os_ + 1)  # insertion after line os_
    return (os_, os_ + ol - 1)


def fn_at(fns, a, b):
    hits = [f for f in fns if f[1] <= b and f[2] >= a]
    # prefer innermost (functions over types)
    hits.sort(key=lambda f: (f[2] - f[1]))
    return hits


def main(files):
    result = {}
    for path in files:
        base_t, ours_t, sr_t = show(BASE, path), show(OURS, path), show(SR, path)
        bf = functions(base_t)
        of = functions(ours_t)
        sf = functions(sr_t)
        oh = hunks(git("diff", "-U0", BASE, OURS, "--", path))
        sh = hunks(git("diff", "-U0", BASE, SR, "--", path))
        entries = {}
        for h in oh:
            a, b = span(h)
            hit = fn_at(bf, a, b)
            key = hit[0][0] if hit else f"<file scope ~{a}>"
            e = entries.setdefault(key, {"plus": 0, "minus": 0, "ours_lines": [], "base": None, "added": []})
            e["plus"] += len(h[4])
            e["minus"] += len(h[5])
            e["ours_lines"].append(h[2])
            e.setdefault("spans", []).append((a, b))
            e["added"] += h[4]
            if hit:
                e["base"] = hit[0]
        for key, e in entries.items():
            if e["base"] is None:
                # file scope: SR overlap by line proximity
                a = int(re.search(r"~(\d+)", key).group(1))
                ov = [x for x in sh if span(x)[0] - 3 <= a <= span(x)[1] + 3]
                e["sr"] = f"file-scope; SR hunks nearby: {len(ov)}" + (f" (+{sum(len(x[4]) for x in ov)}/-{sum(len(x[5]) for x in ov)})" if ov else "")
                e["sr_line"] = None
                continue
            name, fs, fe, sig = e["base"]
            touched = [x for x in sh if span(x)[0] <= fe and span(x)[1] >= fs]
            tp = sum(len(x[4]) for x in touched)
            tm = sum(len(x[5]) for x in touched)
            short = name.split("::")[-1]
            same = [f for f in sf if f[0].split("::")[-1] == short]
            if sr_t is None:
                st = "FILE DELETED/RENAMED in SR"
                sl = None
            elif not same:
                st = "not in SR file"
                sl = None
            else:
                g = same[0]
                sl = g[1]
                if not touched:
                    st = "unchanged"
                else:
                    sigchg = g[3] != sig
                    size = fe - fs + 1
                    frac = tm / max(size, 1)
                    kind = "body rewritten" if frac > 0.5 else "body edited"
                    st = ("signature changed; " if sigchg else "") + f"{kind} (+{tp}/-{tm} of {size} lines)"
            near = [x for x in sh if any(span(x)[0] - 3 <= b2 and span(x)[1] + 3 >= a2 for a2, b2 in e["spans"])]
            if near and sr_t is not None:
                st += f"; {len(near)} SR hunk(s) adjacent to ours"
            e["sr"] = st
            e["sr_line"] = sl
        result[path] = {
            "entries": {k: {kk: vv for kk, vv in v.items() if kk != "base"} | {"base_line": v["base"][1] if v["base"] else None} for k, v in entries.items()},
            "sr_exists": sr_t is not None,
        }
    return result


if __name__ == "__main__":
    files = [l.strip() for l in open(sys.argv[1]) if l.strip()]
    json.dump(main(files), open(sys.argv[2], "w"), indent=1)
