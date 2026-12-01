import Link from "next/link";
import type { TopBuy, Transaction } from "@/lib/api";
import { codeLabel, count, date, money, price, role } from "@/lib/format";
import { Badge, Empty } from "./ui";

const th = "px-4 py-2.5 text-left text-xs font-medium uppercase tracking-wide text-ink-2 whitespace-nowrap";
const thNum = `${th} text-right`;
const td = "px-4 py-2.5 align-top";
const tdNum = `${td} num text-right whitespace-nowrap`;

export function TopBuysTable({ rows }: { rows: TopBuy[] }) {
  if (rows.length === 0) return <Empty>No insider purchases match these filters.</Empty>;
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-sm">
        <thead className="border-b border-line">
          <tr>
            <th className={thNum}>#</th>
            <th className={th}>Company</th>
            <th className={thNum} title="Distinct insiders buying in the window">Buyers</th>
            <th className={thNum}>Trades</th>
            <th className={thNum}>Total bought</th>
            <th className={th}>Signals</th>
            <th className={th}>Last buy</th>
            <th className={thNum} title="Buyers × 2 + log of dollar size + seniority bonus">Score</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-line">
          {rows.map((r, i) => (
            <tr key={r.id} className="hover:bg-plane">
              <td className={`${tdNum} text-ink-2`}>{i + 1}</td>
              <td className={td}>
                <Link href={`/companies/${r.id}`} className="font-medium hover:underline">
                  {r.name}
                </Link>
                {r.ticker && <span className="ml-2 font-mono text-xs text-ink-2">{r.ticker}</span>}
              </td>
              <td className={`${tdNum} font-semibold`}>{r.buyers}</td>
              <td className={tdNum}>{r.trades}</td>
              <td className={`${tdNum} font-medium text-buy-text`}>{money(r.total_value, r.currency)}</td>
              <td className={td}>
                <div className="flex flex-wrap gap-1">
                  {r.buyers >= 3 && <Badge tone="buy">Cluster</Badge>}
                  {r.ceo_cfo_buying ? <Badge tone="buy">CEO/CFO</Badge> : r.officer_buying && <Badge>Officer</Badge>}
                  {r.market === "US" && r.planned_trades > 0 && <Badge>10b5-1 plan</Badge>}
                </div>
              </td>
              <td className={`${td} whitespace-nowrap`}>{date(r.last_trade)}</td>
              <td className={tdNum}>{r.score.toFixed(1)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export function TransactionsTable({ rows, hide }: { rows: Transaction[]; hide?: "company" | "insider" }) {
  if (rows.length === 0) return <Empty>No transactions found.</Empty>;
  return (
    <div className="overflow-x-auto">
      <table className="w-full text-sm">
        <thead className="border-b border-line">
          <tr>
            <th className={th}>Trade date</th>
            {hide !== "company" && <th className={th}>Company</th>}
            {hide !== "insider" && <th className={th}>Insider</th>}
            <th className={th}>Type</th>
            <th className={thNum}>Shares</th>
            <th className={thNum}>Price</th>
            <th className={thNum}>Value</th>
            <th className={thNum}>Owned after</th>
            <th className={th}>Filing</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-line">
          {rows.map((t) => {
            const tone = t.code === "P" ? "buy" : t.code === "S" ? "sell" : "neutral";
            return (
              <tr key={t.id} className="hover:bg-plane">
                <td className={`${td} whitespace-nowrap`}>{date(t.trade_date)}</td>
                {hide !== "company" && (
                  <td className={td}>
                    <Link href={`/companies/${t.company_id}`} className="font-medium hover:underline">
                      {t.company_name}
                    </Link>
                    {t.ticker && <span className="ml-2 font-mono text-xs text-ink-2">{t.ticker}</span>}
                  </td>
                )}
                {hide !== "insider" && (
                  <td className={td}>
                    <Link href={`/insiders/${t.insider_id}`} className="hover:underline">
                      {t.insider_name}
                    </Link>
                    <div className="text-xs text-ink-2">{role(t)}</div>
                  </td>
                )}
                <td className={td}>
                  <div className="flex flex-wrap gap-1">
                    <Badge tone={tone}>{codeLabel(t.code)}</Badge>
                    {t.market === "US" && t.is_10b5_1 && <Badge>10b5-1</Badge>}
                    {t.by_associate ? <Badge>Via associate</Badge> : t.ownership === "I" && <Badge>Indirect</Badge>}
                    {t.share_program && <Badge>Share programme</Badge>}
                  </div>
                </td>
                <td className={tdNum}>{count(t.shares)}</td>
                <td className={tdNum}>{price(t.price, t.currency)}</td>
                <td className={`${tdNum} font-medium ${tone === "buy" ? "text-buy-text" : tone === "sell" ? "text-sell-text" : ""}`}>
                  {t.value ? money(t.value, t.currency) : "–"}
                </td>
                <td className={tdNum}>{count(t.shares_after)}</td>
                <td className={td}>
                  {t.url ? (
                    <a href={t.url} target="_blank" rel="noreferrer" className="whitespace-nowrap text-ink-2 hover:underline">
                      {t.market === "US" ? `Form ${t.form_type}` : "FI notice"} ↗
                    </a>
                  ) : (
                    "–"
                  )}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
