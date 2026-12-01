const int = new Intl.NumberFormat("en-US", { maximumFractionDigits: 0 });
const formatters = new Map<string, Intl.NumberFormat>();

function currencyFormat(currency: string, compact: boolean): Intl.NumberFormat {
  const key = `${currency}:${compact}`;
  let f = formatters.get(key);
  if (!f) {
    f = new Intl.NumberFormat("en-US", {
      style: "currency",
      currency,
      currencyDisplay: currency === "USD" ? "symbol" : "code",
      ...(compact ? { notation: "compact", maximumFractionDigits: 1 } : { maximumFractionDigits: 2 }),
    });
    formatters.set(key, f);
  }
  return f;
}

/** Compact amount, e.g. $1.2M or SEK 3.4M. */
export const money = (v: number | null | undefined, currency = "USD") =>
  v == null ? "–" : currencyFormat(currency, true).format(v);
export const price = (v: number | null | undefined, currency = "USD") =>
  v == null || v === 0 ? "–" : currencyFormat(currency, false).format(v);
export const count = (v: number | null | undefined) => (v == null ? "–" : int.format(v));

export function date(v: string | null | undefined): string {
  if (!v) return "–";
  const d = new Date(v.length === 10 ? `${v}T00:00:00Z` : v);
  return d.toLocaleDateString("en-US", { year: "numeric", month: "short", day: "numeric", timeZone: "UTC" });
}

/** SEC Form 4 transaction codes. */
export const CODE_LABELS: Record<string, string> = {
  P: "Purchase",
  T: "Subscription",
  S: "Sale",
  A: "Grant / award",
  M: "Option exercise",
  X: "Option exercise",
  C: "Conversion",
  F: "Tax withholding",
  G: "Gift",
  D: "Returned to issuer",
  J: "Other",
  W: "Inheritance",
  I: "Discretionary",
};

export const codeLabel = (code: string) => CODE_LABELS[code] ?? code;

export function role(r: {
  officer_title: string | null;
  is_officer: boolean;
  is_director: boolean;
  is_ten_pct_owner: boolean;
}): string {
  const parts: string[] = [];
  if (r.officer_title) parts.push(r.officer_title);
  else if (r.is_officer) parts.push("Officer");
  if (r.is_director) parts.push("Director");
  if (r.is_ten_pct_owner) parts.push("10% owner");
  return parts.join(", ") || "Other";
}
