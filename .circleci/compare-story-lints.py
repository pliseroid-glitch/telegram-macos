import pathlib, re, sys
folder = pathlib.Path(sys.argv[1])
status = {(s,t): int(rc) for s,t,rc in (line.split() for line in (folder / "status.txt").read_text().splitlines())}
def findings(path):
    return {
        re.sub(r":\d+(?::\d+)?:", ":", re.sub(r"\bin \d+(?:\.\d+)? s\b", "", line)).strip()
        for line in path.read_text().splitlines() if not line.startswith("lint-deps:") and line.strip()
    }
bad = False
for stage, tool in status:
    if stage != "candidate" or not status[stage, tool] or tool == "lint-swift-size":
        continue
    new = findings(folder / f"candidate-{tool}.log")
    old = findings(folder / f"baseline-{tool}.log") if status["baseline", tool] else set()
    if new - old or not old:
        bad = True
        print(f"{tool}: new diagnostics:", *sorted(new - old), sep="\n", flush=True)
    else:
        print(f"{tool}: inherited diagnostics only", flush=True)
sys.exit(bad)
