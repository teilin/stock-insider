"use client";

import { useState } from "react";

type Month = { month: string; buy_value: number; sell_value: number };

const W = 1000;
const H = 300;
const PAD = { top: 16, right: 12, bottom: 28, left: 56 };
const R = 4; // rounded data-end radius


function niceMax(v: number): number {
  if (v <= 0) return 1;
  const exp = Math.pow(10, Math.floor(Math.log10(v)));
  for (const m of [1, 2, 2.5, 5, 10]) if (m * exp >= v) return m * exp;
  return 10 * exp;
}

function monthLabel(m: string, short = true) {
  const [y, mo] = m.split("-").map(Number);
  return new Date(Date.UTC(y, mo - 1, 1)).toLocaleDateString("en-US", {
    month: "short",
    year: short ? "2-digit" : "numeric",
    timeZone: "UTC",
  });
}

/** Bar with a rounded end away from the baseline and a square end on it. */
function bar(x: number, w: number, base: number, end: number) {
  const h = Math.abs(end - base);
  if (h < 0.5) return "";
  const r = Math.min(R, h, w / 2);
  if (end < base) {
    // grows upward
    return `M${x},${base}V${end + r}Q${x},${end} ${x + r},${end}H${x + w - r}Q${x + w},${end} ${x + w},${end + r}V${base}Z`;
  }
  return `M${x},${base}V${end - r}Q${x},${end} ${x + r},${end}H${x + w - r}Q${x + w},${end} ${x + w},${end - r}V${base}Z`;
}

/**
 * Mirrored monthly bars: insider purchases above the baseline, sales below,
 * on one shared dollar scale.
 */
export function MonthlyChart({ data, currency = "USD" }: { data: Month[]; currency?: string }) {
  const [hover, setHover] = useState<number | null>(null);
  const compact = new Intl.NumberFormat("en-US", {
    style: "currency",
    currency,
    currencyDisplay: currency === "USD" ? "symbol" : "code",
    notation: "compact",
    maximumFractionDigits: 1,
  });
  const max = niceMax(Math.max(1, ...data.map((d) => Math.max(d.buy_value, d.sell_value))));
  const innerW = W - PAD.left - PAD.right;
  const innerH = H - PAD.top - PAD.bottom;
  const zero = PAD.top + innerH / 2;
  const y = (v: number) => zero - (v / max) * (innerH / 2);
  const step = innerW / data.length;
  const gap = 2;
  const bw = Math.max(2, Math.min(18, step - 6));
  const ticks = [max, max / 2, 0, -max / 2, -max];
  const h = hover != null ? data[hover] : null;

  return (
    <div className="relative">
      <div className="mb-3 flex gap-4 text-xs text-ink-2" aria-hidden>
        <span className="flex items-center gap-1.5">
          <span className="inline-block size-2.5 rounded-sm bg-buy" /> Purchases (above)
        </span>
        <span className="flex items-center gap-1.5">
          <span className="inline-block size-2.5 rounded-sm bg-sell" /> Sales (below)
        </span>
      </div>
      <svg viewBox={`0 0 ${W} ${H}`} className="w-full" role="img" aria-label="Monthly insider purchases and sales">
        {ticks.map((t) => (
          <g key={t}>
            <line
              x1={PAD.left}
              x2={W - PAD.right}
              y1={y(t)}
              y2={y(t)}
              stroke={t === 0 ? "var(--axis)" : "var(--line)"}
              strokeWidth={1}
            />
            <text x={PAD.left - 8} y={y(t)} dy="0.32em" textAnchor="end" fontSize={11} fill="var(--ink-2)">
              {compact.format(Math.abs(t))}
            </text>
          </g>
        ))}
        {data.map((d, i) => {
          const cx = PAD.left + step * i + step / 2;
          const x = cx - bw / 2;
          const dim = hover != null && hover !== i;
          return (
            <g key={d.month} opacity={dim ? 0.45 : 1}>
              <path d={bar(x, bw, zero - gap / 2, y(d.buy_value) - gap / 2)} fill="var(--buy)" />
              <path d={bar(x, bw, zero + gap / 2, y(-d.sell_value) + gap / 2)} fill="var(--sell)" />
              {(i % 3 === 0 || (i === data.length - 1 && i % 3 === 2)) && (
                <text x={cx} y={H - 8} textAnchor="middle" fontSize={11} fill="var(--ink-2)">
                  {monthLabel(d.month)}
                </text>
              )}
              {/* hit target: full column, larger than the mark */}
              <rect
                x={PAD.left + step * i}
                y={PAD.top}
                width={step}
                height={innerH}
                fill="transparent"
                onMouseEnter={() => setHover(i)}
                onMouseLeave={() => setHover(null)}
              />
            </g>
          );
        })}
      </svg>
      {h && hover != null && (
        <div
          className="pointer-events-none absolute top-8 z-10 min-w-40 rounded-lg border border-line bg-surface px-3 py-2 text-xs shadow-lg"
          style={{
            left: `${((PAD.left + step * hover + step / 2) / W) * 100}%`,
            transform: hover > data.length / 2 ? "translateX(calc(-100% - 12px))" : "translateX(12px)",
          }}
        >
          <div className="mb-1 font-medium text-ink">{monthLabel(h.month, false)}</div>
          <div className="flex items-center justify-between gap-4">
            <span className="flex items-center gap-1.5 text-ink-2">
              <span className="inline-block size-2 rounded-sm bg-buy" /> Purchases
            </span>
            <span className="num text-ink">{compact.format(h.buy_value)}</span>
          </div>
          <div className="flex items-center justify-between gap-4">
            <span className="flex items-center gap-1.5 text-ink-2">
              <span className="inline-block size-2 rounded-sm bg-sell" /> Sales
            </span>
            <span className="num text-ink">{compact.format(h.sell_value)}</span>
          </div>
        </div>
      )}
      <details className="mt-3 text-sm">
        <summary className="cursor-pointer text-ink-2">Show as table</summary>
        <table className="mt-2 w-full text-sm">
          <thead>
            <tr className="text-left text-xs text-ink-2">
              <th className="py-1">Month</th>
              <th className="py-1 text-right">Purchases</th>
              <th className="py-1 text-right">Sales</th>
            </tr>
          </thead>
          <tbody>
            {data.map((d) => (
              <tr key={d.month} className="border-t border-line">
                <td className="py-1">{monthLabel(d.month, false)}</td>
                <td className="num py-1 text-right">{compact.format(d.buy_value)}</td>
                <td className="num py-1 text-right">{compact.format(d.sell_value)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </details>
    </div>
  );
}
