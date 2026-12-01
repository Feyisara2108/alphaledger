# Turns the swap log into the price path the Foundry replay reads:
# the last tick of every block where the price moved, relative to the first tick, packed as int24 big-endian.
import csv, struct

SRC = "backtest/data/unichain-eth-usdc-500.csv"
OUT = "backtest/data/path.bin"

last = {}
for r in csv.DictReader(open(SRC)):
    last[int(r["block"])] = int(r["tick"])

ticks = [last[b] for b in sorted(last)]
path = [t for i, t in enumerate(ticks) if i == 0 or t != ticks[i - 1]]
rel = [t - path[0] for t in path]

with open(OUT, "wb") as f:
    for t in rel:
        f.write(struct.pack(">i", t)[1:])

jumps = [abs(rel[i] - rel[i - 1]) for i in range(1, len(rel))]
print(f"{len(rel)} steps, min {min(rel)} max {max(rel)} end {rel[-1]}, largest one-block move {max(jumps)} ticks -> {OUT}")
