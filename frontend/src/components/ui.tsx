import Link from "next/link";
import type { ReactNode } from "react";

export function Card({ title, subtitle, children, action }: {
  title?: string;
  subtitle?: ReactNode;
  children: ReactNode;
  action?: ReactNode;
}) {
  return (
    <section className="rounded-xl border border-line bg-surface">
      {title && (
        <header className="flex flex-wrap items-baseline justify-between gap-2 border-b border-line px-5 py-4">
          <div>
            <h2 className="text-base font-semibold">{title}</h2>
            {subtitle && <p className="mt-0.5 text-sm text-ink-2">{subtitle}</p>}
          </div>
          {action}
        </header>
      )}
      {children}
    </section>
  );
}

export function Stat({ label, value, hint }: { label: string; value: ReactNode; hint?: ReactNode }) {
  return (
    <div className="rounded-xl border border-line bg-surface px-5 py-4">
      <div className="text-sm text-ink-2">{label}</div>
      <div className="num mt-1 text-2xl font-semibold tracking-tight">{value}</div>
      {hint && <div className="mt-1 text-xs text-ink-2">{hint}</div>}
    </div>
  );
}

export function Badge({ children, tone = "neutral" }: { children: ReactNode; tone?: "neutral" | "buy" | "sell" }) {
  const cls =
    tone === "buy"
      ? "border-buy/40 text-buy-text"
      : tone === "sell"
        ? "border-sell/40 text-sell-text"
        : "border-line text-ink-2";
  return (
    <span className={`inline-flex items-center rounded-full border px-2 py-0.5 text-xs font-medium whitespace-nowrap ${cls}`}>
      {children}
    </span>
  );
}

/** A segmented row of links that set one search param. */
export function FilterLinks({ label, param, options, current, base, keep }: {
  label: string;
  param: string;
  options: { value: string; label: string }[];
  current: string;
  base: string;
  keep: Record<string, string | undefined>;
}) {
  return (
    <div className="flex items-center gap-2 text-sm">
      <span className="text-ink-2">{label}</span>
      <div className="flex overflow-hidden rounded-lg border border-line">
        {options.map((o) => {
          const qs = new URLSearchParams();
          for (const [k, v] of Object.entries({ ...keep, [param]: o.value })) if (v) qs.set(k, v);
          const active = o.value === current;
          return (
            <Link
              key={o.value}
              href={`${base}?${qs}`}
              scroll={false}
              aria-current={active ? "true" : undefined}
              className={`border-l border-line px-3 py-1 first:border-l-0 ${active ? "bg-ink text-surface" : "hover:bg-plane"}`}
            >
              {o.label}
            </Link>
          );
        })}
      </div>
    </div>
  );
}

export function Skeleton({ rows = 8 }: { rows?: number }) {
  return (
    <div className="animate-pulse space-y-3 p-5" aria-label="Loading">
      {Array.from({ length: rows }, (_, i) => (
        <div key={i} className="h-5 rounded bg-line" />
      ))}
    </div>
  );
}

export function Empty({ children }: { children: ReactNode }) {
  return <p className="px-5 py-10 text-center text-sm text-ink-2">{children}</p>;
}

export function ApiDown() {
  return (
    <Empty>
      Couldn&apos;t reach the API. Check that the backend is running and <code>API_URL</code> is set.
    </Empty>
  );
}
