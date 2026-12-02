import { useEffect, useState } from "react";
import { Story } from "./pages/Story";
import { Evidence } from "./pages/Evidence";
import { Explorer } from "./pages/Explorer";
import { Vault } from "./pages/Vault";
import { Deck } from "./pages/Deck";
import { Logo } from "./components/Logo";
import { findDeployment } from "./lib/chain";

const ROUTES = [
  { path: "/", label: "Story" },
  { path: "/evidence", label: "Evidence" },
  { path: "/explorer", label: "Explorer" },
  { path: "/app", label: "App" },
];

const REPO = "https://github.com/Feyisara2108/alphaledger";

function useRoute(): string {
  const read = () => window.location.hash.replace(/^#/, "") || "/";
  const [route, setRoute] = useState(read);
  useEffect(() => {
    const on = () => {
      setRoute(read());
      window.scrollTo(0, 0);
    };
    window.addEventListener("hashchange", on);
    return () => window.removeEventListener("hashchange", on);
  }, []);
  return route;
}

type Theme = "light" | "dark" | null;

function useTheme(): [Theme, () => void] {
  const [theme, setTheme] = useState<Theme>(() => {
    try {
      return (localStorage.getItem("theme") as Theme) || null;
    } catch {
      return null;
    }
  });
  useEffect(() => {
    if (theme) document.documentElement.dataset.theme = theme;
    else delete document.documentElement.dataset.theme;
  }, [theme]);
  const toggle = () => {
    const dark = theme ? theme === "dark" : window.matchMedia("(prefers-color-scheme: dark)").matches;
    const next = dark ? "light" : "dark";
    setTheme(next);
    try {
      localStorage.setItem("theme", next);
    } catch {
      // storage can be unavailable; the toggle still works for this visit
    }
  };
  return [theme, toggle];
}

export function Shell() {
  const route = useRoute();
  const [, toggleTheme] = useTheme();
  const deployment = findDeployment();
  const explorer = deployment?.chainId === 1301 ? "https://sepolia.uniscan.xyz/address/" : null;

  if (route.startsWith("/deck")) return <Deck />;

  let page;
  if (route.startsWith("/evidence")) page = <Evidence />;
  else if (route.startsWith("/explorer")) page = <Explorer />;
  else if (route.startsWith("/app")) page = <Vault />;
  else page = <Story />;

  return (
    <>
      <header className="header">
        <div className="wrap header-inner">
          <a href="#/" className="wordmark">
            <Logo />
            <span>AlphaLedger</span>
          </a>
          <nav className="nav">
            {ROUTES.map((r) => (
              <a
                key={r.path}
                href={`#${r.path}`}
                className={(r.path === "/" ? route === "/" : route.startsWith(r.path)) ? "active" : ""}
              >
                {r.label}
              </a>
            ))}
          </nav>
          <a className="btn small header-cta" href="#/app">
            Launch app
          </a>
          <span className="net-badge">{deployment?.chainId === 1301 ? "Unichain Sepolia" : deployment ? "Local chain" : "Replay mode"}</span>
          <button className="icon-btn" onClick={toggleTheme} aria-label="Toggle colour theme" title="Toggle theme">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <circle cx="12" cy="12" r="5" />
              <path d="M12 1v2M12 21v2M4.2 4.2l1.4 1.4M18.4 18.4l1.4 1.4M1 12h2M21 12h2M4.2 19.8l1.4-1.4M18.4 5.6l1.4-1.4" />
            </svg>
          </button>
        </div>
      </header>
      <main>{page}</main>
      <footer className="footer">
        <div className="wrap">
          <div className="footer-grid">
            <div className="footer-brand">
              <a href="#/" className="wordmark" style={{ color: "var(--ink)" }}>
                <Logo size={24} />
                <span>AlphaLedger</span>
              </a>
              <p>Every curator decision, scored on-chain against not making it. Paid only for value added.</p>
            </div>
            <div className="footer-col">
              <h4>Product</h4>
              <a href="#/">Story</a>
              <a href="#/evidence">Evidence</a>
              <a href="#/explorer">Explorer</a>
              <a href="#/app">App</a>
              <a href="#/deck">Slides</a>
              <a href={REPO} target="_blank" rel="noreferrer">
                GitHub ↗
              </a>
            </div>
            <div className="footer-col">
              <h4>Stack</h4>
              <a href="https://docs.uniswap.org/contracts/v4/overview" target="_blank" rel="noreferrer">
                Uniswap v4 ↗
              </a>
              <a href="https://docs.chain.link/data-feeds" target="_blank" rel="noreferrer">
                Chainlink Data Feeds ↗
              </a>
              <a href="https://www.unichain.org" target="_blank" rel="noreferrer">
                Unichain ↗
              </a>
              <a href="https://getfoundry.sh" target="_blank" rel="noreferrer">
                Foundry ↗
              </a>
              <a href="https://viem.sh" target="_blank" rel="noreferrer">
                viem ↗
              </a>
            </div>
            <div className="footer-col">
              <h4>On-chain</h4>
              {explorer && deployment ? (
                <>
                  <a href={explorer + deployment.hook} target="_blank" rel="noreferrer">
                    Hook · Unichain Sepolia ↗
                  </a>
                  <a href={explorer + deployment.poolManager} target="_blank" rel="noreferrer">
                    PoolManager · Unichain Sepolia ↗
                  </a>
                </>
              ) : (
                <span className="soon">Hook · Unichain Sepolia (deploying)</span>
              )}
              <a href="https://sepolia.uniscan.xyz/address/0xd9c93081210dFc33326B2af4C2c11848095E6a9a" target="_blank" rel="noreferrer">
                Chainlink ETH/USD · Unichain Sepolia ↗
              </a>
              <a href="https://uniscan.xyz/address/0x1F98400000000000000000000000000000000004" target="_blank" rel="noreferrer">
                Data source · Unichain ETH/USDC ↗
              </a>
            </div>
          </div>
          <div className="footer-base">
            <span>© 2026 AlphaLedger · UHI11 Hookathon</span>
            <span className="mono">fee = 20% × (vault − never-acted − peak)</span>
          </div>
        </div>
      </footer>
    </>
  );
}
