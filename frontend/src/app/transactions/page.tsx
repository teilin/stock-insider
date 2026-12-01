import { Suspense } from "react";
import Link from "next/link";
import type { Metadata } from "next";
import { api } from "@/lib/api";
import { TransactionsTable } from "@/components/tables";
import { ApiDown, Card, FilterLinks, Skeleton } from "@/components/ui";

export const metadata: Metadata = { title: "All trades" };

const MARKETS = [
  { value: "US", label: "United States" },
  { value: "SE", label: "Sweden" },
];
const CODES = [
  { value: "P", label: "Purchases" },
  { value: "S", label: "Sales" },
  { value: "all", label: "All" },
];
const DAYS = [
  { value: "7", label: "7d" },
  { value: "30", label: "30d" },
  { value: "90", label: "90d" },
];
const MIN_VALUE = [
  { value: "0", label: "Any" },
  { value: "100000", label: "100k+" },
  { value: "1000000", label: "1M+" },
];
const PAGE = 100;

function pick(v: string | string[] | undefined, allowed: { value: string }[], fallback: string) {
  const s = Array.isArray(v) ? v[0] : v;
  return allowed.some((o) => o.value === s) ? s! : fallback;
}

export default function TransactionsPage({ searchParams }: PageProps<"/transactions">) {
  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">All insider trades</h1>
      <Suspense fallback={<Card><Skeleton rows={12} /></Card>}>
        <Feed searchParams={searchParams} />
      </Suspense>
    </div>
  );
}

async function Feed({ searchParams }: { searchParams: PageProps<"/transactions">["searchParams"] }) {
  const sp = await searchParams;
  const market = pick(sp.market, MARKETS, "US");
  const code = pick(sp.code, CODES, "P");
  const days = pick(sp.days, DAYS, "30");
  const minValue = pick(sp.min_value, MIN_VALUE, "0");
  const page = Math.max(0, Number(Array.isArray(sp.page) ? sp.page[0] : sp.page) || 0);
  const keep = { market, code, days, min_value: minValue };
  const rows = await api
    .transactions({
      market,
      code: code === "all" ? undefined : code,
      days: Number(days),
      min_value: minValue === "0" ? undefined : Number(minValue),
      limit: PAGE,
      offset: page * PAGE,
    })
    .catch(() => null);

  const link = (p: number) => `/transactions?${new URLSearchParams({ ...keep, page: String(p) })}`;
  return (
    <Card>
      <div className="flex flex-wrap gap-x-6 gap-y-3 border-b border-line px-5 py-3">
        <FilterLinks label="Market" param="market" options={MARKETS} current={market} base="/transactions" keep={keep} />
        <FilterLinks label="Type" param="code" options={CODES} current={code} base="/transactions" keep={keep} />
        <FilterLinks label="Window" param="days" options={DAYS} current={days} base="/transactions" keep={keep} />
        <FilterLinks label="Size" param="min_value" options={MIN_VALUE} current={minValue} base="/transactions" keep={keep} />
      </div>
      {rows ? <TransactionsTable rows={rows} /> : <ApiDown />}
      {rows && (page > 0 || rows.length === PAGE) && (
        <div className="flex justify-between border-t border-line px-5 py-3 text-sm">
          {page > 0 ? <Link href={link(page - 1)} className="hover:underline">← Newer</Link> : <span />}
          {rows.length === PAGE && <Link href={link(page + 1)} className="hover:underline">Older →</Link>}
        </div>
      )}
    </Card>
  );
}
