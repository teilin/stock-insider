import { Suspense } from "react";
import Link from "next/link";
import { notFound } from "next/navigation";
import { api, ApiError, type CompanyDetail } from "@/lib/api";
import { count, date, money, role } from "@/lib/format";
import { MonthlyChart } from "@/components/monthly-chart";
import { TransactionsTable } from "@/components/tables";
import { Card, Empty, Skeleton, Stat } from "@/components/ui";

export default function CompanyPage({ params }: PageProps<"/companies/[id]">) {
  return (
    <Suspense fallback={<Skeleton rows={14} />}>
      <Company params={params} />
    </Suspense>
  );
}

/** Fill in months with no trades so the chart has an even 24-month axis. */
function last24Months(monthly: CompanyDetail["monthly"]) {
  const byMonth = new Map(monthly.map((m) => [m.month, m]));
  const now = new Date();
  return Array.from({ length: 24 }, (_, i) => {
    const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth() - 23 + i, 1));
    const key = `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, "0")}`;
    return byMonth.get(key) ?? { month: key, buy_value: 0, sell_value: 0 };
  });
}

async function Company({ params }: { params: PageProps<"/companies/[id]">["params"] }) {
  const { id } = await params;
  if (!/^\d+$/.test(id)) notFound();
  const [detail, txns] = await Promise.all([
    api.company(id).catch((e) => {
      if (e instanceof ApiError && e.status === 404) return null;
      throw e;
    }),
    api.transactions({ company_id: Number(id), limit: 200 }),
  ]);
  if (!detail) notFound();
  const { company: c, summary: s } = detail;

  return (
    <div className="space-y-6">
      <div>
        <div className="text-sm text-ink-2">
          {c.market} · {c.id_label} {c.external_id}
        </div>
        <h1 className="mt-1 text-2xl font-semibold tracking-tight">
          {c.name}
          {c.ticker && <span className="ml-3 font-mono text-lg text-ink-2">{c.ticker}</span>}
        </h1>
      </div>

      <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
        <Stat label="Bought (12 mo)" value={<span className="text-buy-text">{money(s.purchase_value, c.currency)}</span>} hint={`${s.purchases} trades`} />
        <Stat label="Insiders buying" value={count(s.buyers)} />
        <Stat label="Sold (12 mo)" value={<span className="text-sell-text">{money(s.sale_value, c.currency)}</span>} hint={`${s.sales} trades`} />
        <Stat label="Insiders selling" value={count(s.sellers)} />
      </div>

      <Card title="Insider purchases vs. sales" subtitle="Open-market trades per month, last 24 months">
        <div className="p-5">
          <MonthlyChart data={last24Months(detail.monthly)} currency={c.currency} />
        </div>
      </Card>

      <Card title="Insiders">
        {detail.insiders.length === 0 ? (
          <Empty>No insider trades recorded.</Empty>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead className="border-b border-line text-left text-xs uppercase tracking-wide text-ink-2">
                <tr>
                  <th className="px-4 py-2.5 font-medium">Name</th>
                  <th className="px-4 py-2.5 font-medium">Role</th>
                  <th className="px-4 py-2.5 text-right font-medium">Bought</th>
                  <th className="px-4 py-2.5 text-right font-medium">Sold</th>
                  <th className="px-4 py-2.5 font-medium">Last trade</th>
                </tr>
              </thead>
              <tbody className="divide-y divide-line">
                {detail.insiders.map((i) => (
                  <tr key={i.id} className="hover:bg-plane">
                    <td className="px-4 py-2.5">
                      <Link href={`/insiders/${i.id}`} className="font-medium hover:underline">{i.name}</Link>
                    </td>
                    <td className="px-4 py-2.5 text-ink-2">{role(i)}</td>
                    <td className="num px-4 py-2.5 text-right text-buy-text">{i.buy_value ? money(i.buy_value, c.currency) : "–"}</td>
                    <td className="num px-4 py-2.5 text-right text-sell-text">{i.sell_value ? money(i.sell_value, c.currency) : "–"}</td>
                    <td className="whitespace-nowrap px-4 py-2.5">{date(i.last_trade)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>

      <Card title="Transactions" subtitle="Most recent 200 non-derivative transactions">
        <TransactionsTable rows={txns} hide="company" />
      </Card>
    </div>
  );
}
