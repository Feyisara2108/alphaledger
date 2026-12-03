import { useCallback, useEffect, useMemo, useState } from "react";
import { BaseError, ContractFunctionRevertedError, decodeEventLog, formatUnits, maxUint256, parseUnits, type Address, type PublicClient } from "viem";
import {
  MAX_SQRT_PRICE_LIMIT,
  MIN_SQRT_PRICE_LIMIT,
  TICK_SPACING,
  chainFor,
  ensureChain,
  erc20Abi,
  ethPriceAtTick,
  findDeployment,
  hookAbi,
  LOG_CHUNK,
  LOG_INDEXER,
  poolKey,
  publicClient,
  readSlot0,
  routerAbi,
  tickForEthPrice,
  walletClient,
  type Deployment,
} from "../lib/chain";
import { num, pct, shortAddr, signClass, signedUsd, usd } from "../lib/format";

interface VaultState {
  tick: number;
  ethPrice: number;
  tickLower: number;
  tickUpper: number;
  totalShares: bigint;
  vaultWeth: number;
  vaultUsdc: number;
  tvl: number;
  cumulativeAlpha: number;
  valueAdded: number;
  highWaterMark: number;
  decisions: number;
  wins: number;
  capacity: number;
  baseCapacity: number;
  feeBps: number;
  curator: Address;
}

interface User {
  address: Address;
  shares: bigint;
  weth: bigint;
  usdc: bigint;
}

interface LedgerRow {
  id: number;
  lower: number;
  upper: number;
  byCurator: boolean;
  alpha: number | null;
  realValue: number | null;
  valueAdded: number | null;
  block: bigint;
}

const E18 = 1e18;

// token amounts of a concentrated position, in floats (fine for display)
function positionAmounts(liq: number, tick: number, lower: number, upper: number) {
  const sp = Math.pow(1.0001, tick / 2);
  const sl = Math.pow(1.0001, lower / 2);
  const su = Math.pow(1.0001, upper / 2);
  if (tick < lower) return [liq * (su - sl) / (sl * su), 0];
  if (tick >= upper) return [0, liq * (su - sl)];
  return [liq * (su - sp) / (sp * su), liq * (sp - sl)];
}

async function readVault(client: PublicClient, d: Deployment): Promise<VaultState> {
  const h = { address: d.hook, abi: hookAbi } as const;
  const [slot0, tl, tu, liq, ts, ca, va, hwm, dec, wins, cap, base, fee, cur, b0, b1] = await Promise.all([
    readSlot0(client, d),
    client.readContract({ ...h, functionName: "tickLower" }),
    client.readContract({ ...h, functionName: "tickUpper" }),
    client.readContract({ ...h, functionName: "liquidity" }),
    client.readContract({ ...h, functionName: "totalShares" }),
    client.readContract({ ...h, functionName: "cumulativeAlpha" }),
    client.readContract({ ...h, functionName: "valueAdded" }),
    client.readContract({ ...h, functionName: "highWaterMark" }),
    client.readContract({ ...h, functionName: "curatorDecisions" }),
    client.readContract({ ...h, functionName: "winningDecisions" }),
    client.readContract({ ...h, functionName: "capacity" }),
    client.readContract({ ...h, functionName: "baseCapacity" }),
    client.readContract({ ...h, functionName: "performanceFeeBps" }),
    client.readContract({ ...h, functionName: "curator" }),
    client.readContract({ address: d.weth, abi: erc20Abi, functionName: "balanceOf", args: [d.hook] }),
    client.readContract({ address: d.usdc, abi: erc20Abi, functionName: "balanceOf", args: [d.hook] }),
  ]);
  const tickLower = Number(tl);
  const tickUpper = Number(tu);
  const [a0, a1] = positionAmounts(Number(liq), slot0.tick, tickLower, tickUpper);
  const [posWeth, posUsdc] = d.wethIsToken0 ? [a0, a1] : [a1, a0];
  const vaultWeth = posWeth / E18 + Number(b0) / E18;
  const vaultUsdc = posUsdc / E18 + Number(b1) / E18;
  const ethPrice = ethPriceAtTick(d, slot0.tick);
  // hook values are in token1; convert to USDC when WETH is token1
  const toUsd = (v: bigint) => (Number(v) / E18) * (d.wethIsToken0 ? 1 : ethPrice);
  return {
    tick: slot0.tick,
    ethPrice,
    tickLower,
    tickUpper,
    totalShares: ts,
    vaultWeth,
    vaultUsdc,
    tvl: vaultWeth * ethPrice + vaultUsdc,
    cumulativeAlpha: toUsd(ca),
    valueAdded: toUsd(va),
    highWaterMark: toUsd(hwm),
    decisions: Number(dec),
    wins: Number(wins),
    capacity: toUsd(cap),
    baseCapacity: toUsd(base),
    feeBps: Number(fee),
    curator: cur,
  };
}

type HookEvent = { eventName: string; args: Record<string, unknown>; block: bigint; key: string };

function decodeHookLog(topics: (`0x${string}` | null)[], data: `0x${string}`, block: bigint, key: string): HookEvent | null {
  try {
    const t = topics.filter((x): x is `0x${string}` => !!x);
    const ev = decodeEventLog({ abi: hookAbi, data, topics: t as [`0x${string}`, ...`0x${string}`[]] });
    return { eventName: ev.eventName, args: ev.args as unknown as Record<string, unknown>, block, key };
  } catch {
    return null;
  }
}

type RawLog = { topics: (`0x${string}` | null)[]; data: `0x${string}`; blockNumber: string; transactionHash: string; logIndex: string };

const decodeRaw = (l: RawLog) => decodeHookLog(l.topics, l.data, BigInt(l.blockNumber), `${l.transactionHash}:${Number(l.logIndex)}`);

// a copy of the history shipped with the site, so the ledger never depends on a rate-limited service
async function snapshotEvents(d: Deployment): Promise<{ events: HookEvent[]; toBlock: bigint } | null> {
  try {
    const r = await fetch(`ledger-${d.chainId}.json`);
    if (!r.ok) return null;
    const j = (await r.json()) as { toBlock: number; logs: RawLog[] };
    return { events: j.logs.map(decodeRaw).filter(Boolean) as HookEvent[], toBlock: BigInt(j.toBlock) };
  } catch {
    return null;
  }
}

// newer history from the block explorer's index; public RPCs either cap log ranges or prune old blocks
async function indexedEvents(d: Deployment, from: bigint): Promise<HookEvent[] | null> {
  const base = LOG_INDEXER[d.chainId];
  if (!base) return null;
  try {
    const r = await fetch(`${base}/api?module=logs&action=getLogs&fromBlock=${from}&toBlock=latest&address=${d.hook}`);
    const j = await r.json();
    if (j.status === "0" && j.message === "No logs found") return [];
    if (!Array.isArray(j.result)) return null;
    return (j.result as RawLog[]).map(decodeRaw).filter(Boolean) as HookEvent[];
  } catch {
    return null;
  }
}

async function rpcEvents(client: PublicClient, d: Deployment, from: bigint, to: bigint): Promise<HookEvent[]> {
  const CHUNK = LOG_CHUNK[d.chainId] ?? 1_000n;
  const ranges: [bigint, bigint][] = [];
  for (let f = from; f <= to; f += CHUNK) ranges.push([f, f + CHUNK - 1n > to ? to : f + CHUNK - 1n]);
  const out: HookEvent[] = [];
  // a few requests at a time keeps public RPCs from rate-limiting us
  for (let k = 0; k < ranges.length; k += 4) {
    const batch = await Promise.all(
      ranges.slice(k, k + 4).map(([f, t]) => client.getLogs({ address: d.hook, fromBlock: f, toBlock: t }).catch(() => [])),
    );
    for (const logs of batch)
      for (const l of logs) {
        const e = decodeHookLog(l.topics as `0x${string}`[], l.data, l.blockNumber ?? 0n, `${l.transactionHash}:${l.logIndex}`);
        if (e) out.push(e);
      }
  }
  return out;
}

async function readLedger(client: PublicClient, d: Deployment, ethPrice: number): Promise<LedgerRow[]> {
  const latest = await client.getBlockNumber();
  const start = BigInt(d.startBlock ?? 0);
  const snap = await snapshotEvents(d);
  const from = snap ? snap.toBlock + 1n : start;
  const seen = new Map<string, HookEvent>();
  for (const e of snap?.events ?? []) seen.set(e.key, e);

  const indexed = await indexedEvents(d, from);
  for (const e of indexed ?? []) seen.set(e.key, e);
  // the newest blocks straight from the chain: the index can lag, or be unavailable
  const window = indexed ? 900n : 20_000n;
  const recentFrom = latest > window ? latest - window : 0n;
  const recent = await rpcEvents(client, d, recentFrom > from ? recentFrom : from, latest).catch(() => []);
  for (const e of recent) seen.set(e.key, e);
  const events = [...seen.values()];
  const opened = events
    .filter((e) => e.eventName === "DecisionOpened")
    .map((e) => ({ args: e.args as { id: bigint; tickLower: number; tickUpper: number; shadowLower: number; shadowUpper: number }, blockNumber: e.block }));
  const settled = events
    .filter((e) => e.eventName === "DecisionSettled")
    .map((e) => ({ args: e.args as { id: bigint; alpha: bigint; realValue: bigint; valueAdded: bigint } }));
  opened.sort((a, b) => Number(a.args.id - b.args.id));
  const toUsd = (v: bigint) => (Number(v) / E18) * (d.wethIsToken0 ? 1 : ethPrice);
  const byId = new Map(settled.map((s) => [Number(s.args.id), s.args]));
  return opened.map((o) => {
    const a = o.args;
    const s = byId.get(Number(a.id));
    return {
      id: Number(a.id),
      lower: Number(a.tickLower),
      upper: Number(a.tickUpper),
      // a curator move has a shadow in a different range; LP flows reopen the same range
      byCurator: a.shadowLower !== a.tickLower || a.shadowUpper !== a.tickUpper,
      alpha: s ? toUsd(s.alpha!) : null,
      realValue: s ? toUsd(s.realValue!) : null,
      valueAdded: s ? toUsd(s.valueAdded!) : null,
      block: o.blockNumber,
    };
  });
}

function errorMessage(e: unknown): string {
  if (e instanceof BaseError) {
    const revert = e.walk((x) => x instanceof ContractFunctionRevertedError);
    if (revert instanceof ContractFunctionRevertedError && revert.data?.errorName) {
      const name = revert.data.errorName;
      const help: Record<string, string> = {
        PriceManipulated: "The price moved more than 2% in this block. Wait a few seconds and try again.",
        PriceOffOracle: "The pool price is too far from the Chainlink ETH/USD price. Trade it back toward the market price first.",
        OracleStale: "The Chainlink price feed is out of date, so new deposits and moves are paused. Withdrawals still work.",
        NotCurator: "Only the curator can rebalance.",
        SameRange: "That's already the current range.",
        CapacityExceeded: "The vault is at its capacity for this curator's track record.",
        InvalidTicks: "The range is invalid.",
        InsufficientShares: "You don't have that many shares.",
      };
      return help[name] ?? name;
    }
    return e.shortMessage;
  }
  return e instanceof Error ? e.message : String(e);
}

export function Vault() {
  const d = useMemo(findDeployment, []);
  const client = useMemo(() => (d ? publicClient(d) : null), [d]);
  const [state, setState] = useState<VaultState | null>(null);
  const [ledger, setLedger] = useState<LedgerRow[]>([]);
  const [user, setUser] = useState<User | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [toast, setToast] = useState<string | null>(null);
  const [loadError, setLoadError] = useState<string | null>(null);

  const [depWeth, setDepWeth] = useState("1");
  const [depUsdc, setDepUsdc] = useState("3000");
  const [wdPct, setWdPct] = useState("50");
  const [tradeEth, setTradeEth] = useState("0.5");
  const [rangeLo, setRangeLo] = useState("");
  const [rangeHi, setRangeHi] = useState("");

  const refresh = useCallback(async () => {
    if (!d || !client) return;
    try {
      const s = await readVault(client, d);
      setState(s);
      setLoadError(null);
      readLedger(client, d, s.ethPrice).then(setLedger).catch(() => undefined);
      if (user) {
        const [shares, weth, usdc] = await Promise.all([
          client.readContract({ address: d.hook, abi: hookAbi, functionName: "sharesOf", args: [user.address] }),
          client.readContract({ address: d.weth, abi: erc20Abi, functionName: "balanceOf", args: [user.address] }),
          client.readContract({ address: d.usdc, abi: erc20Abi, functionName: "balanceOf", args: [user.address] }),
        ]);
        setUser({ address: user.address, shares, weth, usdc });
      }
    } catch (e) {
      setLoadError(errorMessage(e));
    }
  }, [d, client, user]);

  useEffect(() => {
    refresh();
    const t = setInterval(refresh, 8000);
    return () => clearInterval(t);
  }, [refresh]);

  useEffect(() => {
    if (toast) {
      const t = setTimeout(() => setToast(null), 5000);
      return () => clearTimeout(t);
    }
  }, [toast]);

  if (!d || !client) {
    return (
      <section className="section">
        <div className="wrap">
          <div className="section-head">
            <span className="eyebrow">App</span>
            <h1 className="h-section">The live vault.</h1>
          </div>
          <div className="notice">
            The testnet deployment isn't published yet. Meanwhile, the <a href="#/explorer">explorer</a> runs the hook's real logic on a real
            week of Unichain prices. To run the app locally, start <span className="mono">anvil</span>, run the deploy and seed scripts, then{" "}
            <span className="mono">npm run dev</span>.
          </div>
        </div>
      </section>
    );
  }

  const connect = async () => {
    try {
      await ensureChain(d);
      const [address] = await walletClient(d).requestAddresses();
      setUser({ address, shares: 0n, weth: 0n, usdc: 0n });
    } catch (e) {
      setToast(errorMessage(e));
    }
  };

  // sends one or more transactions, waiting for each, then refreshes
  const send = async (label: string, calls: (() => Promise<`0x${string}`>)[]) => {
    if (!user) return;
    setBusy(label);
    try {
      await ensureChain(d);
      for (const call of calls) {
        const hash = await call();
        await client.waitForTransactionReceipt({ hash });
      }
      setToast(`${label}: done`);
      await refresh();
    } catch (e) {
      setToast(errorMessage(e));
    } finally {
      setBusy(null);
    }
  };

  const w = () => walletClient(d);
  const account = user?.address as Address;
  const chain = chainFor(d);

  const approveIfNeeded = async (token: Address, spender: Address, amount: bigint) => {
    const allowance = await client.readContract({ address: token, abi: erc20Abi, functionName: "allowance", args: [account, spender] });
    if (allowance >= amount) return null;
    return w().writeContract({ account, chain, address: token, abi: erc20Abi, functionName: "approve", args: [spender, maxUint256] });
  };

  const faucet = () =>
    send("Test tokens", [
      () => w().writeContract({ account, chain, address: d.weth, abi: erc20Abi, functionName: "mint", args: [account, parseUnits("10", 18)] }),
      () => w().writeContract({ account, chain, address: d.usdc, abi: erc20Abi, functionName: "mint", args: [account, parseUnits("30000", 18)] }),
    ]);

  const deposit = async () => {
    const weth = parseUnits(depWeth || "0", 18);
    const usdcAmt = parseUnits(depUsdc || "0", 18);
    const [a0, a1] = d.wethIsToken0 ? [weth, usdcAmt] : [usdcAmt, weth];
    const steps: (() => Promise<`0x${string}`>)[] = [];
    const aw = await approveIfNeeded(d.weth, d.hook, weth).catch(() => null);
    if (aw) await client.waitForTransactionReceipt({ hash: aw });
    const au = await approveIfNeeded(d.usdc, d.hook, usdcAmt).catch(() => null);
    if (au) await client.waitForTransactionReceipt({ hash: au });
    steps.push(() => w().writeContract({ account, chain, address: d.hook, abi: hookAbi, functionName: "deposit", args: [a0, a1] }));
    await send("Deposit", steps);
  };

  const withdraw = () => {
    if (!user) return;
    const shares = (user.shares * BigInt(Math.round(Number(wdPct) * 100))) / 10_000n;
    return send("Withdraw", [() => w().writeContract({ account, chain, address: d.hook, abi: hookAbi, functionName: "withdraw", args: [shares] })]);
  };

  const trade = async (sellEth: boolean) => {
    const key = poolKey(d);
    const amountEth = parseUnits(tradeEth || "0", 18);
    const tokenIn = sellEth ? d.weth : d.usdc;
    const amountIn = sellEth ? amountEth : (amountEth * BigInt(Math.round((state?.ethPrice ?? 0) * 1e6))) / 1_000_000n;
    const ap = await approveIfNeeded(tokenIn, d.swapRouter, amountIn).catch(() => null);
    if (ap) await client.waitForTransactionReceipt({ hash: ap });
    const zeroForOne = (tokenIn === key.currency0);
    await send(sellEth ? "Sell ETH" : "Buy ETH", [
      () =>
        w().writeContract({
          account,
          chain,
          address: d.swapRouter,
          abi: routerAbi,
          functionName: "swap",
          args: [
            key,
            { zeroForOne, amountSpecified: -amountIn, sqrtPriceLimitX96: zeroForOne ? MIN_SQRT_PRICE_LIMIT : MAX_SQRT_PRICE_LIMIT },
            { takeClaims: false, settleUsingBurn: false },
            "0x",
          ],
        }),
    ]);
  };

  const rebalance = () => {
    const a = tickForEthPrice(d, Number(rangeLo));
    const b = tickForEthPrice(d, Number(rangeHi));
    const lower = Math.min(a, b);
    const upper = Math.max(a, b) === lower ? lower + TICK_SPACING : Math.max(a, b);
    return send("Rebalance", [() => w().writeContract({ account, chain, address: d.hook, abi: hookAbi, functionName: "rebalance", args: [lower, upper] })]);
  };

  const isCurator = !!user && !!state && user.address.toLowerCase() === state.curator.toLowerCase();
  const rangeLoUsd = state ? Math.min(ethPriceAtTick(d, state.tickLower), ethPriceAtTick(d, state.tickUpper)) : 0;
  const rangeHiUsd = state ? Math.max(ethPriceAtTick(d, state.tickLower), ethPriceAtTick(d, state.tickUpper)) : 0;
  const inRange = state ? state.tick >= state.tickLower && state.tick < state.tickUpper : false;
  const userValue = user && state && state.totalShares > 0n ? (Number(user.shares) / Number(state.totalShares)) * state.tvl : 0;
  const winRate = state && state.decisions ? state.wins / state.decisions : 0;
  const explorer = chain.blockExplorers?.default.url;

  return (
    <>
      <section className="section" style={{ paddingBottom: 32, borderBottom: "none" }}>
        <div className="wrap">
          <div className="row" style={{ justifyContent: "space-between", alignItems: "end", marginBottom: 28 }}>
            <div className="section-head" style={{ marginBottom: 0 }}>
              <span className="eyebrow">
                App · {chain.name}
                {explorer && (
                  <>
                    {" · "}
                    <a href={`${explorer}/address/${d.hook}`} target="_blank" rel="noreferrer">
                      hook {shortAddr(d.hook)}
                    </a>
                  </>
                )}
              </span>
              <h1 className="h-section">WETH / USDC curated vault</h1>
            </div>
            {user ? (
              <span className="mono" style={{ fontSize: 13, padding: "6px 12px", border: "1px solid var(--rule)", borderRadius: 4 }}>
                {shortAddr(user.address)}
                {isCurator ? " · curator" : ""}
              </span>
            ) : (
              <button className="btn" onClick={connect}>
                Connect wallet
              </button>
            )}
          </div>

          {loadError && <div className="notice" style={{ marginBottom: 16 }}>Couldn't read the vault: {loadError}</div>}

          <div className="grid-4">
            <div className="card">
              <span className="stat-label">Vault value</span>
              <span className="stat-value">{state ? usd(state.tvl) : "…"}</span>
              <span className="muted mono" style={{ fontSize: 12 }}>
                {state ? `${num(state.vaultWeth, 3)} WETH + ${usd(state.vaultUsdc)}` : ""}
              </span>
            </div>
            <div className="card">
              <span className="stat-label">Value added vs. never acting</span>
              <span className={`stat-value ${state ? signClass(state.valueAdded, 0.01) : ""}`}>
                {state ? signedUsd(state.valueAdded) : "…"}
              </span>
              <span className="muted mono" style={{ fontSize: 12 }}>
                {state ? `high-water mark ${usd(state.highWaterMark, 2)}` : ""}
              </span>
            </div>
            <div className="card">
              <span className="stat-label">Curator record</span>
              <span className="stat-value">{state ? `${state.wins}/${state.decisions}` : "…"}</span>
              <span className="muted mono" style={{ fontSize: 12 }}>
                {state ? `${(winRate * 100).toFixed(0)}% winning · ${state.feeBps / 100}% fee` : ""}
              </span>
            </div>
            <div className="card">
              <span className="stat-label">Capacity unlocked</span>
              <span className="stat-value">{state ? `${Math.round(state.capacity / state.baseCapacity)}×` : "…"}</span>
              <span className="muted mono" style={{ fontSize: 12 }}>
                {state ? `${usd(state.capacity)} cap` : ""}
              </span>
            </div>
          </div>
        </div>
      </section>

      <section className="section" style={{ paddingTop: 0 }}>
        <div className="wrap explorer">
          <div className="book">
            <div className="book-head">
              <span className="book-title">On-chain decision ledger</span>
              <span className="mono muted" style={{ fontSize: 12 }}>
                ETH {state ? usd(state.ethPrice, 2) : "…"} · range {state ? `${usd(rangeLoUsd)}–${usd(rangeHiUsd)}` : "…"}{" "}
                {state && <span className={`chip ${inRange ? "gain" : "loss"}`}>{inRange ? "in range" : "out of range"}</span>}
              </span>
            </div>
            <div className="ledger-scroll">
              <table className="ledger">
                <thead>
                  <tr>
                    <th>#</th>
                    <th>Opened by</th>
                    <th>Range</th>
                    <th className="num">Alpha</th>
                    <th className="num">Value added</th>
                  </tr>
                </thead>
                <tbody>
                  {[...ledger].reverse().map((r) => {
                    const lo = Math.min(ethPriceAtTick(d, r.lower), ethPriceAtTick(d, r.upper));
                    const hi = Math.max(ethPriceAtTick(d, r.lower), ethPriceAtTick(d, r.upper));
                    return (
                      <tr key={r.id} className={r.alpha === null ? "pending" : ""}>
                        <td>{r.id}</td>
                        <td className="desc">{r.byCurator ? "Curator" : <span className="muted">LP flow</span>}</td>
                        <td>
                          {usd(lo)}–{usd(hi)}
                        </td>
                        <td className={`num ${r.alpha !== null && r.byCurator ? signClass(r.alpha, 0.01) : "muted"}`}>
                          {r.alpha === null ? "open" : signedUsd(r.alpha)}
                        </td>
                        <td className={`num ${r.valueAdded !== null ? signClass(r.valueAdded, 0.01) : ""}`}>
                          {r.valueAdded === null ? "" : signedUsd(r.valueAdded)}
                        </td>
                      </tr>
                    );
                  })}
                  {ledger.length === 0 && (
                    <tr>
                      <td colSpan={5} className="desc muted">
                        No decisions yet.
                      </td>
                    </tr>
                  )}
                </tbody>
              </table>
            </div>
            <div className="book-foot">
              <span>LP-flow rows are measured but never credited to the curator.</span>
            </div>
          </div>

          <div style={{ display: "grid", gap: 16 }}>
            {!user ? (
              <div className="panel">
                <h3 className="h-card">Try it</h3>
                <p className="muted">
                  Connect a wallet on {chain.name} to get test tokens, deposit, trade against the pool, and watch the ledger update. You'll need a
                  little testnet ETH for gas.
                </p>
                <button className="btn" onClick={connect}>
                  Connect wallet
                </button>
              </div>
            ) : (
              <>
                <div className="panel">
                  <div className="row" style={{ justifyContent: "space-between" }}>
                    <h3 className="h-card">Your position</h3>
                    <button className="btn ghost small" onClick={faucet} disabled={!!busy}>
                      Get test tokens
                    </button>
                  </div>
                  <p className="mono" style={{ fontSize: 13 }}>
                    {usd(userValue, 2)} in the vault · wallet {num(Number(formatUnits(user.weth, 18)), 3)} WETH,{" "}
                    {usd(Number(formatUnits(user.usdc, 18)))}
                  </p>
                  <div className="grid-2">
                    <div className="field">
                      <label htmlFor="dw">WETH</label>
                      <input id="dw" value={depWeth} onChange={(e) => setDepWeth(e.target.value)} inputMode="decimal" />
                    </div>
                    <div className="field">
                      <label htmlFor="du">USDC</label>
                      <input id="du" value={depUsdc} onChange={(e) => setDepUsdc(e.target.value)} inputMode="decimal" />
                    </div>
                  </div>
                  <button className="btn" onClick={deposit} disabled={!!busy}>
                    {busy === "Deposit" ? "Depositing…" : "Deposit"}
                  </button>
                  <div className="row">
                    <div className="field" style={{ flex: 1 }}>
                      <label htmlFor="wp">Withdraw % of your shares</label>
                      <input id="wp" value={wdPct} onChange={(e) => setWdPct(e.target.value)} inputMode="decimal" />
                    </div>
                    <button className="btn ghost" style={{ alignSelf: "end" }} onClick={withdraw} disabled={!!busy || user.shares === 0n}>
                      Withdraw
                    </button>
                  </div>
                </div>

                <div className="panel">
                  <h3 className="h-card">Trade against the pool</h3>
                  <p className="muted" style={{ fontSize: 14 }}>
                    Move the price to give the curator something to react to. Every swap marks both shadows.
                  </p>
                  <div className="field">
                    <label htmlFor="te">Amount (ETH)</label>
                    <input id="te" value={tradeEth} onChange={(e) => setTradeEth(e.target.value)} inputMode="decimal" />
                  </div>
                  <div className="row">
                    <button className="btn ghost" onClick={() => trade(true)} disabled={!!busy}>
                      Sell ETH
                    </button>
                    <button className="btn ghost" onClick={() => trade(false)} disabled={!!busy}>
                      Buy ETH
                    </button>
                  </div>
                </div>

                {isCurator && (
                  <div className="panel" style={{ borderColor: "var(--accent)" }}>
                    <h3 className="h-card">Curator desk</h3>
                    <p className="muted" style={{ fontSize: 14 }}>
                      Move the vault's range. The current decision settles and gets its line in the ledger.
                    </p>
                    <div className="grid-2">
                      <div className="field">
                        <label htmlFor="rl">Lower (ETH $)</label>
                        <input id="rl" value={rangeLo} placeholder={state ? String(Math.round(state.ethPrice * 0.95)) : ""} onChange={(e) => setRangeLo(e.target.value)} inputMode="decimal" />
                      </div>
                      <div className="field">
                        <label htmlFor="rh">Upper (ETH $)</label>
                        <input id="rh" value={rangeHi} placeholder={state ? String(Math.round(state.ethPrice * 1.05)) : ""} onChange={(e) => setRangeHi(e.target.value)} inputMode="decimal" />
                      </div>
                    </div>
                    <div className="row">
                      <button
                        className="btn ghost small"
                        onClick={() => {
                          if (!state) return;
                          setRangeLo(String(Math.round(state.ethPrice * 0.95)));
                          setRangeHi(String(Math.round(state.ethPrice * 1.05)));
                        }}
                      >
                        ±5% around price
                      </button>
                      <button className="btn" onClick={rebalance} disabled={!!busy || !rangeLo || !rangeHi}>
                        {busy === "Rebalance" ? "Rebalancing…" : "Rebalance"}
                      </button>
                    </div>
                  </div>
                )}
              </>
            )}
            {state && (
              <p className="muted" style={{ fontSize: 13 }}>
                Sum of decision alphas {pct(state.cumulativeAlpha / Math.max(state.tvl, 1), 3)} of the vault. Pay follows value added.
              </p>
            )}
          </div>
        </div>
      </section>
      {toast && <div className="toast">{toast}</div>}
    </>
  );
}
