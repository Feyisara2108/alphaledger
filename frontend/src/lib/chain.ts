import {
  createPublicClient,
  createWalletClient,
  custom,
  defineChain,
  encodeAbiParameters,
  fallback,
  http,
  keccak256,
  parseAbi,
  type Address,
  type Chain,
  type PublicClient,
} from "viem";

export interface Deployment {
  chainId: number;
  startBlock?: number;
  poolManager: Address;
  hook: Address;
  swapRouter: Address;
  weth: Address;
  usdc: Address;
  curator: Address;
  oracle?: Address;
  wethIsToken0: boolean;
}

export const FEE = 3000;
export const TICK_SPACING = 60;

export const unichainSepolia = defineChain({
  id: 1301,
  name: "Unichain Sepolia",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: ["https://sepolia.unichain.org"] } },
  blockExplorers: { default: { name: "Uniscan", url: "https://sepolia.uniscan.xyz" } },
  testnet: true,
});

export const anvil = defineChain({
  id: 31337,
  name: "Local anvil",
  nativeCurrency: { name: "Ether", symbol: "ETH", decimals: 18 },
  rpcUrls: { default: { http: ["http://127.0.0.1:8545"] } },
  testnet: true,
});

const CHAINS: Record<number, Chain> = { 1301: unichainSepolia, 31337: anvil };

// deployments/<chainId>.json written by script/Deploy.s.sol; the testnet one wins when present
const files = import.meta.glob("../../../deployments/*.json", { eager: true, import: "default" }) as Record<string, Deployment>;

export function findDeployment(): Deployment | null {
  const all = Object.values(files);
  return all.find((d) => d.chainId === 1301) ?? (import.meta.env.DEV ? all.find((d) => d.chainId === 31337) : undefined) ?? null;
}

export function chainFor(d: Deployment): Chain {
  return CHAINS[d.chainId];
}

// publicnode first for reads; the official RPC as a fallback
const READ_RPC: Record<number, string[]> = {
  1301: ["https://unichain-sepolia-rpc.publicnode.com", "https://sepolia.unichain.org"],
};

export const LOG_CHUNK: Record<number, bigint> = { 1301: 1_000n, 31337: 1_000_000n };

// Blockscout keeps the full event history and allows browser requests
export const LOG_INDEXER: Record<number, string> = { 1301: "https://unichain-sepolia.blockscout.com" };

export function publicClient(d: Deployment): PublicClient {
  const urls = READ_RPC[d.chainId];
  const transport = urls ? fallback(urls.map((u) => http(u))) : http();
  return createPublicClient({ chain: chainFor(d), transport }) as PublicClient;
}

type Eip1193 = { request: (args: { method: string; params?: unknown[] }) => Promise<unknown> };

export function injected(): Eip1193 | null {
  return ((window as unknown as { ethereum?: Eip1193 }).ethereum ?? null);
}

export function walletClient(d: Deployment) {
  const eth = injected();
  if (!eth) throw new Error("No browser wallet found. Install MetaMask or Rabby.");
  return createWalletClient({ chain: chainFor(d), transport: custom(eth) });
}

export async function ensureChain(d: Deployment) {
  const eth = injected();
  if (!eth) return;
  const chain = chainFor(d);
  const hex = `0x${chain.id.toString(16)}`;
  try {
    await eth.request({ method: "wallet_switchEthereumChain", params: [{ chainId: hex }] });
  } catch {
    await eth.request({
      method: "wallet_addEthereumChain",
      params: [
        {
          chainId: hex,
          chainName: chain.name,
          nativeCurrency: chain.nativeCurrency,
          rpcUrls: chain.rpcUrls.default.http,
          blockExplorerUrls: chain.blockExplorers ? [chain.blockExplorers.default.url] : [],
        },
      ],
    });
  }
}

export const hookAbi = parseAbi([
  "function totalShares() view returns (uint256)",
  "function sharesOf(address) view returns (uint256)",
  "function curator() view returns (address)",
  "function tickLower() view returns (int24)",
  "function tickUpper() view returns (int24)",
  "function liquidity() view returns (uint128)",
  "function cumulativeAlpha() view returns (int256)",
  "function valueAdded() view returns (int256)",
  "function highWaterMark() view returns (int256)",
  "function curatorDecisions() view returns (uint256)",
  "function winningDecisions() view returns (uint256)",
  "function capacity() view returns (uint256)",
  "function baseCapacity() view returns (uint256)",
  "function performanceFeeBps() view returns (uint256)",
  "function deposit(uint256 amount0, uint256 amount1) returns (uint256)",
  "function withdraw(uint256 shares) returns (uint256, uint256)",
  "function rebalance(int24 newLower, int24 newUpper)",
  "event DecisionOpened(uint256 indexed id, int24 tickLower, int24 tickUpper, int24 shadowLower, int24 shadowUpper, uint128 liquidity)",
  "event DecisionSettled(uint256 indexed id, int256 alpha, uint256 realValue, uint256 shadowValue, int256 valueAdded)",
  "event PerformanceFeePaid(uint256 feeValue, uint256 shares, int256 highWaterMark)",
  "error NotCurator()",
  "error PriceManipulated()",
  "error PriceOffOracle()",
  "error OracleStale()",
  "error CapacityExceeded()",
  "error SameRange()",
  "error InvalidTicks()",
  "error InsufficientShares()",
  "error ZeroShares()",
]);

export const erc20Abi = parseAbi([
  "function balanceOf(address) view returns (uint256)",
  "function allowance(address, address) view returns (uint256)",
  "function approve(address, uint256) returns (bool)",
  "function mint(address, uint256)",
]);

export const managerAbi = parseAbi(["function extsload(bytes32 slot) view returns (bytes32)"]);

export const routerAbi = parseAbi([
  "struct PoolKey { address currency0; address currency1; uint24 fee; int24 tickSpacing; address hooks; }",
  "struct SwapParams { bool zeroForOne; int256 amountSpecified; uint160 sqrtPriceLimitX96; }",
  "struct TestSettings { bool takeClaims; bool settleUsingBurn; }",
  "function swap(PoolKey key, SwapParams params, TestSettings testSettings, bytes hookData) payable returns (int256)",
]);

export function poolKey(d: Deployment) {
  const [currency0, currency1] = d.wethIsToken0 ? [d.weth, d.usdc] : [d.usdc, d.weth];
  return { currency0, currency1, fee: FEE, tickSpacing: TICK_SPACING, hooks: d.hook };
}

export function poolId(d: Deployment): `0x${string}` {
  const k = poolKey(d);
  return keccak256(
    encodeAbiParameters(
      [{ type: "address" }, { type: "address" }, { type: "uint24" }, { type: "int24" }, { type: "address" }],
      [k.currency0, k.currency1, k.fee, k.tickSpacing, k.hooks],
    ),
  );
}

// PoolManager stores pools in mapping slot 6; slot0 packs sqrtPriceX96 (160 bits) then tick (24 bits)
export async function readSlot0(client: PublicClient, d: Deployment) {
  const slot = keccak256(encodeAbiParameters([{ type: "bytes32" }, { type: "uint256" }], [poolId(d), 6n]));
  const word = BigInt(await client.readContract({ address: d.poolManager, abi: managerAbi, functionName: "extsload", args: [slot] }));
  const sqrtPriceX96 = word & ((1n << 160n) - 1n);
  let tick = Number((word >> 160n) & 0xffffffn);
  if (tick >= 0x800000) tick -= 0x1000000;
  return { sqrtPriceX96, tick };
}

// all mock tokens use 18 decimals, so token1 per token0 is just the tick price
export function ethPriceAtTick(d: Deployment, tick: number): number {
  const p = Math.pow(1.0001, tick);
  return d.wethIsToken0 ? p : 1 / p;
}

export function tickForEthPrice(d: Deployment, usd: number): number {
  const t = Math.log(usd) / Math.log(1.0001);
  const raw = d.wethIsToken0 ? t : -t;
  return Math.round(raw / TICK_SPACING) * TICK_SPACING;
}

export const MIN_SQRT_PRICE_LIMIT = 4295128739n + 1n;
export const MAX_SQRT_PRICE_LIMIT = 1461446703485210103287273052203988822378723970342n - 1n;
