import { Suspense } from "react";
import Link from "next/link";
import { notFound } from "next/navigation";
import { api, ApiError } from "@/lib/api";
import { date, money, role } from "@/lib/format";
import { TransactionsTable } from "@/components/tables";
import { Card, Skeleton, Stat } from "@/components/ui";

export default function InsiderPage({ params }: PageProps<"/insiders/[id]">) {
  return (
    <Suspense fallback={<Skeleton rows={14} />}>
      <Insider params={params} />
    </Suspense>
  );
}

async function Insider({ params }: { params: PageProps<"/insiders/[id]">["params"] }) {
  const { id } = await params;
  if (!/^\d+$/.test(id)) notFound();
  const [detail, txns] = await Promise.all([
    api.insider(id).catch((e) => {
      if (e instanceof ApiError && e.status === 404) return null;
      throw e;
    }),
    api.transactions({ insider_id: Number(id), limit: 200 }),
  ]);
  if (!detail) notFound();
  const bought = detail.companies.reduce((a, c) => a + c.buy_value, 0);
  const sold = detail.companies.reduce((a, c) => a + c.sell_value, 0);

  return (
    <div className="space-y-6">
      <div>
        <div className="text-sm text-ink-2">
          {detail.insider.market}
          {detail.insider.market === "US" && ` · CIK ${detail.insider.external_id}`}
        </div>
        <h1 className="mt-1 text-2xl font-semibold tracking-tight">{detail.insider.name}</h1>
      </div>

      <div className="grid grid-cols-2 gap-4 md:grid-cols-3">
        <Stat label="Total bought" value={<span className="text-buy-text">{money(bought, detail.insider.currency)}</span>} />
        <Stat label="Total sold" value={<span className="text-sell-text">{money(sold, detail.insider.currency)}</span>} />
        <Stat label="Companies" value={detail.companies.length} />
      </div>

      <Card title="Companies">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead className="border-b border-line text-left text-xs uppercase tracking-wide text-ink-2">
              <tr>
                <th className="px-4 py-2.5 font-medium">Company</th>
                <th className="px-4 py-2.5 font-medium">Role</th>
                <th className="px-4 py-2.5 text-right font-medium">Bought</th>
                <th className="px-4 py-2.5 text-right font-medium">Sold</th>
                <th className="px-4 py-2.5 font-medium">Last trade</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-line">
              {detail.companies.map((c) => (
                <tr key={c.id} className="hover:bg-plane">
                  <td className="px-4 py-2.5">
                    <Link href={`/companies/${c.id}`} className="font-medium hover:underline">{c.name}</Link>
                    {c.ticker && <span className="ml-2 font-mono text-xs text-ink-2">{c.ticker}</span>}
                  </td>
                  <td className="px-4 py-2.5 text-ink-2">{role(c)}</td>
                  <td className="num px-4 py-2.5 text-right text-buy-text">{c.buy_value ? money(c.buy_value, detail.insider.currency) : "–"}</td>
                  <td className="num px-4 py-2.5 text-right text-sell-text">{c.sell_value ? money(c.sell_value, detail.insider.currency) : "–"}</td>
                  <td className="whitespace-nowrap px-4 py-2.5">{date(c.last_trade)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </Card>

      <Card title="Transactions">
        <TransactionsTable rows={txns} hide="insider" />
      </Card>
    </div>
  );
}
