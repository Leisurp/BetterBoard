"""Tries nearby weights one at a time and keeps what helps. Never looks at held-out cases.

Usage: python3 -I tune.py <simulator id> <bench dir> name=value ...
"""
import os, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
sim, out = sys.argv[1:3]
w = dict((k, float(v)) for k, v in (a.split("=") for a in sys.argv[3:]))
GOAL = {"misspelt": 1.5, "joined": 1, "keep": 2, "sentence": 4, "touch-normal-right": 3, "touch-normal-wrong": 1.2,
        "touch-sloppy-wrong": .6, "in-sentence-wrong": 2, "slip-swap": .5, "slip-miss": .4, "slip-extra": .5, "caps": .5}
def score(weights):
    env = dict(os.environ, SIMCTL_CHILD_BENCH=",".join(f"{k}={v:.3f}" for k, v in weights.items()))
    r = subprocess.run(["xcrun", "simctl", "spawn", sim, f"{out}/bench", f"{out}/cases.tsv"], env=env, capture_output=True, text=True).stdout
    total = 0
    for cat, g in GOAL.items():
        m = re.search(rf"^{cat} +\d+ +([\d.]+)% +([\d.]+)% +([\d.]+)%", r, re.M)
        # A wrong change is worse than doing nothing; being in the bar is worth a little.
        total += g * (float(m[1]) + .1 * float(m[2]) - .6 * float(m[3]))
    return total
best = score(w); print("start", round(best, 1), w, flush=True)
for step in (.3, .15):
    for k in list(w):
        tries = [dict(w, **{k: w[k] * (1 + d)}) for d in (-step, step, 2 * step)]
        with ThreadPoolExecutor(3) as ex: got = list(ex.map(score, tries))
        i = max(range(3), key=got.__getitem__)
        if got[i] > best + .5:
            best, w = got[i], tries[i]; print(round(best, 1), k, round(w[k], 3), flush=True)
print(" ".join(f"{k}={v:.3f}" for k, v in w.items()))
