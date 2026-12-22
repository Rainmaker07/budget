"""Summarises a macOS `sample` call tree (CI): where the main thread spent
its time during the Mac tab-switch benchmark. Usage: profile_summary.py FILE [MODE]"""
import re, sys, collections
path = sys.argv[1]
mode = sys.argv[2] if len(sys.argv) > 2 else "tide"
lines = open(path, errors="replace").read().split("\n")
# main thread section
start = None
for i, l in enumerate(lines):
    if re.match(r"^\s+\d+ Thread_", l) and ("main-thread" in l or "Main Thread" in l):
        start = i; break
if start is None:
    for i, l in enumerate(lines):
        if re.match(r"^\s+\d+ Thread_", l):
            start = i; break  # the first thread listed is the main thread
if start is None:
    print("no main thread; the file starts:")
    for l in lines[:60]: print("  " + l[:200])
    for l in [l for l in lines if "Thread" in l][:20]: print("  T " + l[:200])
    sys.exit(0)
print("thread:", lines[start].strip()[:160])
base = len(lines[start]) - len(lines[start].lstrip())
rx = re.compile(r"^([\s+!:|]*)(\d+) (.*)$")
nodes = []  # (depth, count, sym)
for l in lines[start+1:]:
    m = rx.match(l)
    if not m:
        break
    pre, cnt, sym = m.groups()
    depth = len(pre)
    if depth <= base: break
    sym = re.sub(r"\s+\+ \d+\s+\[0x[0-9a-f,]+\].*$", "", sym)
    sym = re.sub(r"\s+\[0x[0-9a-f,]+\].*$", "", sym)
    nodes.append((depth, int(cnt), sym))
total = int(rx.match(lines[start]).group(2))
# compute self time and inclusive with path dedupe
incl = collections.Counter(); selfc = collections.Counter()
stack = []
for idx, (d, c, s) in enumerate(nodes):
    while stack and stack[-1][0] >= d: stack.pop()
    onpath = {x[2] for x in stack}
    if s not in onpath: incl[s] += c
    childsum = 0
    for d2, c2, s2 in nodes[idx+1:]:
        if d2 <= d: break
        if childsum == 0: cd = d2
        if d2 == cd: childsum += c2
    selfc[s] += c - childsum
    stack.append((d, c, s))
idle = sum(v for k, v in selfc.items() if "mach_msg" in k)
print(f"main thread samples {total}, idle(mach_msg) {idle}, busy {total-idle}")
def show(counter, filt, n):
    for s, v in counter.most_common(100000):
        if filt(s):
            print(f"{v:7d}  {s[:200]}")
            n -= 1
            if n == 0: break
if mode == "tide":
    print("== inclusive, Tide code"); show(incl, lambda s: "(in Tides)" in s, 70)
elif mode == "all":
    print("== inclusive, all"); show(incl, lambda s: True, 120)
elif mode == "self":
    print("== self"); show(selfc, lambda s: "mach_msg" not in s, 60)
elif mode == "selfmod":
    mod = collections.Counter()
    for s, v in selfc.items():
        m = re.search(r"\(in ([^)]+)\)", s); mod[m.group(1) if m else "?"] += v
    for k, v in mod.most_common(30): print(f"{v:7d} {k}")

if mode == "phases":
    keys = ["NSToolbarView layout", "updateConstraintsForSubtreeIfNeeded]", "NSAnimationContext runAnimationGroup",
            "AdaptiveColumns.arrange(", "ViewGraphRootValueUpdater.render(", "NSHostingView.layout()",
            "ScrollViewLayoutComputer.Engine.sizeThatFits", "DynamicContainerInfo.updateItems",
            "GlassEffect", "Text.Resolved", "CoreText", "NSTitlebar", "toolbar", "Toolbar"]
    print("== phases (inclusive samples)")
    for k in keys:
        v = sum(c for s, c in incl.items() if k in s and not any(k in t for t in []))
        best = max(((c, s) for s, c in incl.items() if k in s), default=(0, ""))
        print(f"{best[0]:7d}  {k}   [{best[1][:110]}]")
    print("== view bodies (inclusive)")
    show(incl, lambda s: "body.getter" in s and "(in Tides)" in s and not s.startswith("closure") and "protocol witness" not in s, 40)

if mode.startswith("under:"):
    key = mode[6:]
    sub = collections.Counter()
    i = 0
    while i < len(nodes):
        d, c, s = nodes[i]
        if key in s:
            j = i + 1
            path = []
            while j < len(nodes) and nodes[j][0] > d:
                d2, c2, s2 = nodes[j]
                while path and path[-1][0] >= d2: path.pop()
                if s2 not in {p[1] for p in path}: sub[s2] += c2
                path.append((d2, s2))
                j += 1
            i = j
        else:
            i += 1
    print(f"== under {key}")
    show(sub, lambda s: True, 45)

if mode == "phases":
    # Waiting inside a call (not the run loop's idle wait): the main thread
    # blocked on another process, typically the window server drawing.
    waits = collections.Counter()
    path = []
    for idx, (d, c, sym) in enumerate(nodes):
        while path and path[-1][0] >= d: path.pop()
        path.append((d, sym))
        is_leaf = idx + 1 >= len(nodes) or nodes[idx + 1][0] <= d
        if is_leaf and "mach_msg" in sym and not any("__CFRunLoopServiceMachPort" in p[1] for p in path):
            caller = next((p[1] for p in reversed(path) if "mach_msg" not in p[1] and "libsystem_kernel" not in p[1]), "?")
            waits[caller] += c
    total_wait = sum(waits.values())
    print(f"== blocked waiting on other processes: {total_wait} samples (counted as idle above)")
    show(waits, lambda s: True, 8)
