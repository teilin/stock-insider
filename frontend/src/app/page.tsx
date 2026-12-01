import { Suspense } from "react";
import Link from "next/link";
import { api, type Market } from "@/lib/api";
import { count, date, money } from "@/lib/format";
import { TopBuysTable, TransactionsTable } from "@/components/tables";
import { ApiDown, Card, FilterLinks, Skeleton, Stat } from "@/components/ui";

/** Used if the API's market list can't be loaded. */
const FALLBACK_MARKETS: Market[] = [
  { code: "US", name: "United States", currency: "USD", source: "SEC EDGAR Form 4", id_label: "CIK", companies: 0 },
  { code: "SE", name: "Sweden", currency: "SEK", source: "Finansinspektionen", id_label: "LEI", companies: 0 },
];

const DAYS = [
  { value: "7", label: "7d" },
  { value: "30", label: "30d" },
  { value: "90", label: "90d" },
  { value: "365", label: "1y" },
];
const BUYERS = [
  { value: "1", label: "Any" },
  { value: "2", label: "2+" },
  { value: "3", label: "3+" },
];
const MIN_VALUE = [
  { value: "0", label: "Any" },
  { value: "100000", label: "100k+" },
  { value: "1000000", label: "1M+" },
];

function pick(v: string | string[] | undefined, allowed: { value: string }[], fallback: string) {
  const s = Array.isArray(v) ? v[0] : v;
  return allowed.some((o) => o.value === s) ? s! : fallback;
}

export default function Home({ searchParams }: PageProps<"/">) {
  return (
    <div className="space-y-8">
      <div>
        <h1 className="text-2xl font-semibold tracking-tight">Where insiders are buying</h1>
        <p className="mt-1 max-w-2xl text-sm text-ink-2">
          Open-market purchases by executives, directors and major owners, from US SEC Form 4 filings and
          Sweden&apos;s insider register. Several insiders buying with their own money around the same time is
          the strongest signal.
        </p>
      </div>
      <Suspense fallback={<div className="h-24" />}>
        <StatsRow />
      </Suspense>
      <Suspense fallback={<Card title="Top insider buying"><Skeleton /></Card>}>
        <TopBuys searchParams={searchParams} />
      </Suspense>
      <Suspense fallback={<Card title="Latest purchases"><Skeleton /></Card>}>
        <LatestPurchases searchParams={searchParams} />
      </Suspense>
    </div>
  );
}

async function StatsRow() {
  const s = await api.stats().catch(() => null);
  if (!s) return null;
  const updated = s.markets
    .filter((m) => m.last_day)
    .map((m) => `${m.market} through ${date(m.last_day)}`)
    .join(" · ");
  return (
    <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
      <Stat label="Companies tracked" value={count(s.companies)} />
      <Stat label="Insiders" value={count(s.insiders)} />
      <Stat label="Transactions" value={count(s.transactions)} />
      <Stat label="Latest trade" value={date(s.latest_trade)} hint={updated || undefined} />
    </div>
  );
}

async function TopBuys({ searchParams }: { searchParams: PageProps<"/">["searchParams"] }) {
  const sp = await searchParams;
  const markets = await api.markets().catch(() => FALLBACK_MARKETS);
  const marketOptions = markets.map((m) => ({ value: m.code, label: m.name }));
  const market = pick(sp.market, marketOptions, "US");
  const currency = markets.find((m) => m.code === market)?.currency ?? "USD";
  const days = pick(sp.days, DAYS, "30");
  const buyers = pick(sp.buyers, BUYERS, "1");
  const minValue = pick(sp.min_value, MIN_VALUE, "0");
  const keep = { market, days, buyers, min_value: minValue };
  const rows = await api
    .topBuys({ market, days: Number(days), min_buyers: Number(buyers), min_value: Number(minValue), limit: 50 })
    .catch(() => null);
  const total = rows?.reduce((a, r) => a + r.total_value, 0) ?? 0;

  return (
    <Card
      title="Top insider buying"
      subtitle={rows ? `${rows.length} companies · ${money(total, currency)} bought in the last ${DAYS.find((d) => d.value === days)!.label}` : undefined}
      action={<FilterLinks label="Market" param="market" options={marketOptions} current={market} base="/" keep={keep} />}
    >
      <div className="flex flex-wrap gap-x-6 gap-y-3 border-b border-line px-5 py-3">
        <FilterLinks label="Window" param="days" options={DAYS} current={days} base="/" keep={keep} />
        <FilterLinks label="Buyers" param="buyers" options={BUYERS} current={buyers} base="/" keep={keep} />
        <FilterLinks label="Size" param="min_value" options={MIN_VALUE} current={minValue} base="/" keep={keep} />
      </div>
      {rows ? <TopBuysTable rows={rows} /> : <ApiDown />}
    </Card>
  );
}

async function LatestPurchases({ searchParams }: { searchParams: PageProps<"/">["searchParams"] }) {
  const sp = await searchParams;
  const market = (Array.isArray(sp.market) ? sp.market[0] : sp.market) === "SE" ? "SE" : "US";
  const rows = await api.transactions({ market, code: "P", limit: 15 }).catch(() => null);
  return (
    <Card
      title="Latest purchases"
      action={
        <Link href={`/transactions?market=${market}&code=P`} className="text-sm text-ink-2 hover:text-ink">
          View all →
        </Link>
      }
    >
      {rows ? <TransactionsTable rows={rows} /> : <ApiDown />}
    </Card>
  );
}
