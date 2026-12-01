# Writes frontend/public/replay/meta.json: pool facts, real dates and the block of every 40th replay step.
import csv, json, urllib.request

RPC = "https://mainnet.unichain.org"
SRC = "backtest/data/unichain-eth-usdc-500.csv"
OUT = "frontend/public/replay/meta.json"
EVERY = 40


def timestamp(block):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "eth_getBlockByNumber", "params": [hex(block), False]}).encode()
    req = urllib.request.Request(RPC, body, {"Content-Type": "application/json", "User-Agent": "backtest"})
    return int(json.load(urllib.request.urlopen(req, timeout=60))["result"]["timestamp"], 16)


rows = list(csv.DictReader(open(SRC)))
last = {}
for r in rows:
    last[int(r["block"])] = int(r["tick"])
blocks = sorted(last)
# same path as prepare_path.py: blocks where the price moved
steps = [b for i, b in enumerate(blocks) if i == 0 or last[b] != last[blocks[i - 1]]]

t0 = int(rows[0]["tick"])
meta = {
    "pool": "Unichain ETH/USDC 0.05% (Uniswap v4)",
    "poolId": "0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9",
    "swaps": len(rows),
    "fromBlock": blocks[0],
    "toBlock": blocks[-1],
    "fromTime": timestamp(blocks[0]),
    "toTime": timestamp(blocks[-1]),
    "startTick": t0,
    "startPrice": round(1.0001 ** t0 * 1e12, 2),
    "steps": len(steps),
    "every": EVERY,
    "stepBlocks": steps[::EVERY] + [steps[-1]],
}
json.dump(meta, open(OUT, "w"))
print(f"{meta['steps']} steps, {len(meta['stepBlocks'])} block marks -> {OUT}")
