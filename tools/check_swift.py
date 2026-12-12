import os, re, sys

root = r"D:\MoodifyiOS\MoodifyiOS"

def strip(s):
    # remove string literals (simple, handles escapes and \(...) nesting crudely), line/block comments
    out = []
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if s.startswith("//", i):
            j = s.find("\n", i)
            i = n if j < 0 else j
            continue
        if s.startswith("/*", i):
            j = s.find("*/", i + 2)
            i = n if j < 0 else j + 2
            continue
        if s.startswith('"""', i):
            j = s.find('"""', i + 3)
            i = n if j < 0 else j + 3
            out.append('""')
            continue
        if c == '"':
            i += 1
            while i < n:
                if s[i] == "\\":
                    # skip interpolation contents' parens balance: replace \( ... ) with space
                    if i + 1 < n and s[i + 1] == "(":
                        depth = 1
                        i += 2
                        while i < n and depth > 0:
                            if s[i] == "(":
                                depth += 1
                            elif s[i] == ")":
                                depth -= 1
                            i += 1
                        continue
                    i += 2
                    continue
                if s[i] == '"':
                    i += 1
                    break
                i += 1
            out.append('""')
            continue
        out.append(c)
        i += 1
    return "".join(out)

problems = 0
for dirpath, _, files in os.walk(root):
    for fn in sorted(files):
        if not fn.endswith(".swift"):
            continue
        p = os.path.join(dirpath, fn)
        raw = open(p, encoding="utf-8").read()
        s = strip(raw)
        for a, b, name in [("{", "}", "braces"), ("(", ")", "parens"), ("[", "]", "brackets")]:
            if s.count(a) != s.count(b):
                print(f"{p}: {name} imbalance {a}={s.count(a)} {b}={s.count(b)}")
                problems += 1
        # suspicious leftovers
        for pat in [r"\$env\.settings\.", r"TODO", r"placeholder replaced"]:
            if re.search(pat, raw):
                print(f"{p}: suspicious pattern {pat}")
                problems += 1
print("problems:", problems)
