import { Suspense } from "react";
import Link from "next/link";
import type { Metadata } from "next";
import { api } from "@/lib/api";
import { ApiDown, Card, Empty, Skeleton } from "@/components/ui";

export const metadata: Metadata = { title: "Search" };

export default function SearchPage({ searchParams }: PageProps<"/search">) {
  return (
    <Suspense fallback={<Skeleton />}>
      <Results searchParams={searchParams} />
    </Suspense>
  );
}

async function Results({ searchParams }: { searchParams: PageProps<"/search">["searchParams"] }) {
  const sp = await searchParams;
  const q = (Array.isArray(sp.q) ? sp.q[0] : sp.q)?.trim().slice(0, 100) ?? "";
  if (!q) return <Empty>Type a ticker, company or insider name in the search box.</Empty>;
  const res = await api.search(q).catch(() => null);

  return (
    <div className="space-y-6">
      <h1 className="text-2xl font-semibold tracking-tight">Results for &ldquo;{q}&rdquo;</h1>
      {!res ? (
        <Card><ApiDown /></Card>
      ) : (
        <div className="grid gap-6 md:grid-cols-2">
          <Card title="Companies">
            {res.companies.length === 0 ? <Empty>No companies.</Empty> : (
              <ul className="divide-y divide-line">
                {res.companies.map((c) => (
                  <li key={c.id}>
                    <Link href={`/companies/${c.id}`} className="flex justify-between px-5 py-3 hover:bg-plane">
                      <span className="font-medium">{c.name}</span>
                      <span className="font-mono text-sm text-ink-2">{c.ticker}</span>
                    </Link>
                  </li>
                ))}
              </ul>
            )}
          </Card>
          <Card title="Insiders">
            {res.insiders.length === 0 ? <Empty>No insiders.</Empty> : (
              <ul className="divide-y divide-line">
                {res.insiders.map((i) => (
                  <li key={i.id}>
                    <Link href={`/insiders/${i.id}`} className="block px-5 py-3 hover:bg-plane">{i.name}</Link>
                  </li>
                ))}
              </ul>
            )}
          </Card>
        </div>
      )}
    </div>
  );
}
