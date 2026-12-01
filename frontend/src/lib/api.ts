import "server-only";
import { connection } from "next/server";

// Server-side only: the API is reached over the internal network.
// Read at request time so one Docker image works in every environment.
function apiBase(): string {
  return process.env.API_URL ?? "http://localhost:8080";
}

export class ApiError extends Error {
  constructor(
    public status: number,
    message: string,
  ) {
    super(message);
  }
}

async function get<T>(path: string, params?: Record<string, string | number | undefined>): Promise<T> {
  await connection(); // always render with fresh data at request time
  const url = new URL(path, apiBase());
  for (const [k, v] of Object.entries(params ?? {})) {
    if (v !== undefined && v !== "") url.searchParams.set(k, String(v));
  }
  const res = await fetch(url, { cache: "no-store" });
  if (!res.ok) throw new ApiError(res.status, `${res.status} from ${url.pathname}`);
  return res.json() as Promise<T>;
}

// Postgres NUMERIC arrives as JSON numbers; dates as "YYYY-MM-DD".

export type TopBuy = {
  id: number;
  name: string;
  ticker: string | null;
  market: string;
  currency: string;
  buyers: number;
  trades: number;
  total_value: number;
  total_shares: number;
  first_trade: string;
  last_trade: string;
  officer_buying: boolean;
  ceo_cfo_buying: boolean;
  planned_trades: number;
  score: number;
};

export type Transaction = {
  id: number;
  trade_date: string | null;
  code: string;
  acquired_disposed: string | null;
  shares: number | null;
  price: number | null;
  value: number | null;
  shares_after: number | null;
  ownership: string | null;
  security_title: string | null;
  is_derivative: boolean;
  currency: string;
  venue: string | null;
  isin: string | null;
  by_associate: boolean;
  share_program: boolean;
  company_id: number;
  company_name: string;
  ticker: string | null;
  market: string;
  insider_id: number;
  insider_name: string;
  is_director: boolean;
  is_officer: boolean;
  is_ten_pct_owner: boolean;
  officer_title: string | null;
  filed_at: string | null;
  url: string | null;
  is_10b5_1: boolean;
  form_type: string;
};

export type Roles = {
  officer_title: string | null;
  is_director: boolean;
  is_officer: boolean;
  is_ten_pct_owner: boolean;
};

export type CompanyDetail = {
  company: {
    id: number;
    name: string;
    ticker: string | null;
    market: string;
    external_id: string;
    currency: string;
    id_label: string;
  };
  summary: {
    purchases: number;
    purchase_value: number;
    buyers: number;
    sales: number;
    sale_value: number;
    sellers: number;
  };
  monthly: { month: string; buy_value: number; sell_value: number }[];
  insiders: (Roles & { id: number; name: string; buy_value: number; sell_value: number; last_trade: string })[];
};

export type InsiderDetail = {
  insider: { id: number; name: string; market: string; external_id: string; currency: string };
  companies: (Roles & {
    id: number;
    name: string;
    ticker: string | null;
    purchases: number;
    buy_value: number;
    sales: number;
    sell_value: number;
    last_trade: string;
  })[];
};

export type SearchResult = {
  companies: { id: number; name: string; ticker: string | null; market: string }[];
  insiders: { id: number; name: string; market: string }[];
};

export type Stats = {
  companies: number;
  insiders: number;
  filings: number;
  transactions: number;
  latest_trade: string | null;
  markets: { market: string; name: string; currency: string; source: string; last_day: string | null; last_run: string | null; filings: number }[];
};

export type Market = { code: string; name: string; currency: string; source: string; id_label: string; companies: number };

export const api = {
  stats: () => get<Stats>("/api/stats"),
  markets: () => get<Market[]>("/api/markets"),
  topBuys: (p: { market?: string; days?: number; min_value?: number; min_buyers?: number; limit?: number }) =>
    get<TopBuy[]>("/api/top-buys", p),
  transactions: (p: {
    market?: string;
    code?: string;
    company_id?: number;
    insider_id?: number;
    days?: number;
    min_value?: number;
    limit?: number;
    offset?: number;
  }) => get<Transaction[]>("/api/transactions", p),
  company: (id: string) => get<CompanyDetail>(`/api/companies/${encodeURIComponent(id)}`),
  insider: (id: string) => get<InsiderDetail>(`/api/insiders/${encodeURIComponent(id)}`),
  search: (q: string) => get<SearchResult>("/api/search", { q }),
};
