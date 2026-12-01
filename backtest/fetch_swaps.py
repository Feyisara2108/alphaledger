# Downloads every swap of the Unichain ETH/USDC 0.05% Uniswap v4 pool over a block range.
# usage: python3 backtest/fetch_swaps.py <days> [rpc]
import json, sys, time, urllib.request, concurrent.futures as cf

RPC = sys.argv[2] if len(sys.argv) > 2 else "https://mainnet.unichain.org"
POOL_MANAGER = "0x1F98400000000000000000000000000000000004"
POOL_ID = "0x3258f413c7a88cda2fa8709a589d221a80f6574f63df5a5b6774485d8acc39d9"
SWAP_TOPIC = "0x40e9cecb9f5f1f1c5b9c97dec2917b7ee92e57ba5563708daca94dd84ad7112f"
CHUNK = 1000
OUT = "backtest/data/unichain-eth-usdc-500.csv"


def rpc(method, params):
    body = json.dumps({"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).encode()
    req = urllib.request.Request(RPC, body, {"Content-Type": "application/json", "User-Agent": "backtest"})
    # the public RPC rate-limits, so back off and retry
    for attempt in range(10):
        try:
            res = json.load(urllib.request.urlopen(req, timeout=60))
            if "error" not in res:
                return res["result"]
        except Exception:
            pass
        time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"{method} failed: {params}")


def signed(word, bits):
    v = int(word, 16) & ((1 << bits) - 1)
    return v - (1 << bits) if v >> (bits - 1) else v


def logs(start):
    return rpc("eth_getLogs", [{
        "address": POOL_MANAGER,
        "topics": [SWAP_TOPIC, POOL_ID],
        "fromBlock": hex(start),
        "toBlock": hex(start + CHUNK - 1),
    }])


def main():
    days = float(sys.argv[1])
    head = int(rpc("eth_blockNumber", []), 16)
    first = head - int(days * 86400)
    starts = range(first, head + 1, CHUNK)
    rows = []
    with cf.ThreadPoolExecutor(3) as ex:
        for i, chunk in enumerate(ex.map(logs, starts)):
            for lg in chunk:
                d = lg["data"][2:]
                w = [d[i:i + 64] for i in range(0, len(d), 64)]
                rows.append((int(lg["blockNumber"], 16), int(lg["logIndex"], 16),
                             signed(w[0], 128), signed(w[1], 128), int(w[2], 16), signed(w[4], 24)))
            if i % 50 == 0:
                print(f"{i}/{len(starts)} chunks, {len(rows)} swaps", file=sys.stderr)
    rows.sort()
    with open(OUT, "w") as f:
        f.write("block,logIndex,amount0,amount1,sqrtPriceX96,tick\n")
        for r in rows:
            f.write(",".join(map(str, r)) + "\n")
    print(f"{len(rows)} swaps, blocks {first}-{head} -> {OUT}")


if __name__ == "__main__":
    main()
