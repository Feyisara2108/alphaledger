import { useEffect, useState } from "react";
import { Story } from "./pages/Story";
import { Evidence } from "./pages/Evidence";
import { Explorer } from "./pages/Explorer";
import { Vault } from "./pages/Vault";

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

export function Logo() {
  return (
    <svg width="26" height="26" viewBox="0 0 32 32" aria-hidden="true">
      <rect width="32" height="32" rx="7" fill="var(--ink)" />
      <path d="M8 22h16M8 16h10M8 10h13" stroke="var(--paper)" strokeWidth="2.4" strokeLinecap="round" />
      <circle cx="24" cy="16" r="2.6" fill="var(--gain)" />
    </svg>
  );
}

export function Shell() {
  const route = useRoute();
  const [, toggleTheme] = useTheme();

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
            <span>
              Alpha<em>Ledger</em>
            </span>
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
        <div className="wrap footer-inner">
          <span>AlphaLedger · a Uniswap v4 hook · UHI11 Hookathon</span>
          <span>
            <a href={REPO} target="_blank" rel="noreferrer">
              Source on GitHub
            </a>
          </span>
        </div>
      </footer>
    </>
  );
}
