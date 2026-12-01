//! SQL for every API endpoint. Each query returns exactly one row with one
//! JSON column, built by Postgres, which the server sends as-is.
//! A NULL result means "not found".

/// Companies ranked by insider open-market buying (code 'P').
/// $1 market, $2 window in days, $3 min total value, $4 min distinct buyers, $5 limit
///
/// Score heuristic: distinct buyers dominate (cluster buying), then dollar
/// size (log scale), then seniority (CEO/CFO/President > other officers).
pub const top_buys =
    \\WITH buys AS (
    \\  SELECT t.company_id, t.insider_id, t.value, t.shares, t.trade_date, f.is_10b5_1,
    \\         fo.is_officer, fo.officer_title
    \\  FROM transactions t
    \\  JOIN filings f   ON f.id = t.filing_id
    \\  JOIN companies c ON c.id = t.company_id
    \\  JOIN markets m   ON m.code = c.market
    \\  LEFT JOIN filing_owners fo ON fo.filing_id = t.filing_id AND fo.insider_id = t.insider_id
    \\  WHERE c.market = $1
    \\    AND t.code = 'P' AND NOT t.is_derivative AND t.value > 0
    \\    AND t.currency = m.currency          -- only sum the market's own currency
    \\    AND f.form_type <> '4/A'             -- US amendments duplicate the original
    \\    AND t.trade_date >= current_date - $2::int
    \\), agg AS (
    \\  SELECT company_id,
    \\         count(DISTINCT insider_id)  AS buyers,
    \\         count(*)                    AS trades,
    \\         sum(value)                  AS total_value,
    \\         sum(shares)                 AS total_shares,
    \\         max(trade_date)             AS last_trade,
    \\         min(trade_date)             AS first_trade,
    \\         coalesce(bool_or(is_officer), false) AS officer_buying,
    \\         coalesce(bool_or(officer_title ~* '(chief executive|\mceo\M|chief financial|\mcfo\M|president)'), false) AS ceo_cfo_buying,
    \\         count(*) FILTER (WHERE is_10b5_1) AS planned_trades
    \\  FROM buys GROUP BY company_id
    \\)
    \\SELECT coalesce(json_agg(r ORDER BY r.score DESC, r.total_value DESC), '[]'::json) FROM (
    \\  SELECT c.id, c.name, c.ticker, c.market, m.currency,
    \\         a.buyers, a.trades, round(a.total_value, 2) AS total_value, a.total_shares,
    \\         a.first_trade, a.last_trade, a.officer_buying, a.ceo_cfo_buying, a.planned_trades,
    \\         round((a.buyers * 2
    \\                + ln(1 + a.total_value / 100000.0)
    \\                + CASE WHEN a.ceo_cfo_buying THEN 2 WHEN a.officer_buying THEN 1 ELSE 0 END)::numeric, 2) AS score
    \\  FROM agg a JOIN companies c ON c.id = a.company_id JOIN markets m ON m.code = c.market
    \\  WHERE a.total_value >= $3::numeric AND a.buyers >= $4::int
    \\  ORDER BY score DESC, a.total_value DESC
    \\  LIMIT $5::int
    \\) r
;

/// Transaction feed with optional filters.
/// $1 market, $2 code, $3 company_id, $4 insider_id, $5 days, $6 min value,
/// $7 limit, $8 offset, $9 include derivative rows
pub const transactions =
    \\SELECT coalesce(json_agg(r), '[]'::json) FROM (
    \\  SELECT t.id, t.trade_date, t.code, t.acquired_disposed, t.shares, t.price,
    \\         round(t.value, 2) AS value, t.shares_after, t.ownership, t.security_title, t.is_derivative,
    \\         t.currency, t.venue, t.isin, t.by_associate, t.share_program,
    \\         c.id AS company_id, c.name AS company_name, c.ticker, c.market,
    \\         i.id AS insider_id, i.name AS insider_name,
    \\         coalesce(fo.is_director, false) AS is_director,
    \\         coalesce(fo.is_officer, false) AS is_officer,
    \\         coalesce(fo.is_ten_pct_owner, false) AS is_ten_pct_owner,
    \\         fo.officer_title,
    \\         f.filed_at, f.url, f.is_10b5_1, f.form_type
    \\  FROM transactions t
    \\  JOIN filings f   ON f.id = t.filing_id
    \\  JOIN companies c ON c.id = t.company_id
    \\  JOIN insiders i  ON i.id = t.insider_id
    \\  LEFT JOIN filing_owners fo ON fo.filing_id = t.filing_id AND fo.insider_id = t.insider_id
    \\  WHERE ($1::text IS NULL OR c.market = $1)
    \\    AND ($2::text IS NULL OR t.code = $2)
    \\    AND ($3::bigint IS NULL OR t.company_id = $3::bigint)
    \\    AND ($4::bigint IS NULL OR t.insider_id = $4::bigint)
    \\    AND ($5::int IS NULL OR t.trade_date >= current_date - $5::int)
    \\    AND ($6::numeric IS NULL OR t.value >= $6::numeric)
    \\    AND ($9::boolean OR NOT t.is_derivative)
    \\  ORDER BY t.trade_date DESC NULLS LAST, t.id DESC
    \\  LIMIT $7::int OFFSET $8::int
    \\) r
;

/// $1 company id
pub const company =
    \\SELECT CASE WHEN c.id IS NULL THEN NULL ELSE json_build_object(
    \\  'company', json_build_object('id', c.id, 'name', c.name, 'ticker', c.ticker,
    \\                               'market', c.market, 'external_id', c.external_id,
    \\                               'currency', m.currency, 'id_label', m.id_label),
    \\  'summary', (
    \\    SELECT json_build_object(
    \\      'purchases',      count(*) FILTER (WHERE code = 'P'),
    \\      'purchase_value', coalesce(round(sum(value) FILTER (WHERE code = 'P'), 2), 0),
    \\      'buyers',         count(DISTINCT insider_id) FILTER (WHERE code = 'P'),
    \\      'sales',          count(*) FILTER (WHERE code = 'S'),
    \\      'sale_value',     coalesce(round(sum(value) FILTER (WHERE code = 'S'), 2), 0),
    \\      'sellers',        count(DISTINCT insider_id) FILTER (WHERE code = 'S'))
    \\    FROM transactions
    \\    WHERE company_id = c.id AND NOT is_derivative AND currency = m.currency
    \\      AND trade_date >= current_date - 365),
    \\  'monthly', (
    \\    SELECT coalesce(json_agg(m ORDER BY m.month), '[]'::json) FROM (
    \\      SELECT to_char(date_trunc('month', trade_date), 'YYYY-MM') AS month,
    \\             coalesce(round(sum(value) FILTER (WHERE code = 'P'), 2), 0) AS buy_value,
    \\             coalesce(round(sum(value) FILTER (WHERE code = 'S'), 2), 0) AS sell_value
    \\      FROM transactions
    \\      WHERE company_id = c.id AND NOT is_derivative AND currency = m.currency
    \\        AND trade_date >= date_trunc('month', current_date) - interval '23 months'
    \\      GROUP BY 1) m),
    \\  'insiders', (
    \\    SELECT coalesce(json_agg(x ORDER BY x.buy_value DESC, x.last_trade DESC), '[]'::json) FROM (
    \\      SELECT i.id, i.name,
    \\             (array_agg(fo.officer_title ORDER BY t.trade_date DESC) FILTER (WHERE fo.officer_title IS NOT NULL))[1] AS officer_title,
    \\             coalesce(bool_or(fo.is_director), false) AS is_director,
    \\             coalesce(bool_or(fo.is_officer), false) AS is_officer,
    \\             coalesce(bool_or(fo.is_ten_pct_owner), false) AS is_ten_pct_owner,
    \\             coalesce(round(sum(t.value) FILTER (WHERE t.code = 'P'), 2), 0) AS buy_value,
    \\             coalesce(round(sum(t.value) FILTER (WHERE t.code = 'S'), 2), 0) AS sell_value,
    \\             max(t.trade_date) AS last_trade
    \\      FROM transactions t
    \\      JOIN insiders i ON i.id = t.insider_id
    \\      LEFT JOIN filing_owners fo ON fo.filing_id = t.filing_id AND fo.insider_id = t.insider_id
    \\      WHERE t.company_id = c.id AND NOT t.is_derivative AND t.currency = m.currency
    \\      GROUP BY i.id, i.name
    \\      ORDER BY buy_value DESC, last_trade DESC
    \\      LIMIT 100) x)
    \\) END
    \\FROM (SELECT 1) one
    \\LEFT JOIN companies c ON c.id = $1::bigint
    \\LEFT JOIN markets m   ON m.code = c.market
;

/// $1 insider id
pub const insider =
    \\SELECT CASE WHEN i.id IS NULL THEN NULL ELSE json_build_object(
    \\  'insider', json_build_object('id', i.id, 'name', i.name, 'market', i.market,
    \\                               'external_id', i.external_id, 'currency', m.currency),
    \\  'companies', (
    \\    SELECT coalesce(json_agg(x ORDER BY x.last_trade DESC NULLS LAST), '[]'::json) FROM (
    \\      SELECT c.id, c.name, c.ticker,
    \\             (array_agg(fo.officer_title ORDER BY t.trade_date DESC) FILTER (WHERE fo.officer_title IS NOT NULL))[1] AS officer_title,
    \\             coalesce(bool_or(fo.is_director), false) AS is_director,
    \\             coalesce(bool_or(fo.is_officer), false) AS is_officer,
    \\             coalesce(bool_or(fo.is_ten_pct_owner), false) AS is_ten_pct_owner,
    \\             count(*) FILTER (WHERE t.code = 'P') AS purchases,
    \\             coalesce(round(sum(t.value) FILTER (WHERE t.code = 'P'), 2), 0) AS buy_value,
    \\             count(*) FILTER (WHERE t.code = 'S') AS sales,
    \\             coalesce(round(sum(t.value) FILTER (WHERE t.code = 'S'), 2), 0) AS sell_value,
    \\             max(t.trade_date) AS last_trade
    \\      FROM transactions t
    \\      JOIN companies c ON c.id = t.company_id
    \\      LEFT JOIN filing_owners fo ON fo.filing_id = t.filing_id AND fo.insider_id = t.insider_id
    \\      WHERE t.insider_id = i.id AND NOT t.is_derivative AND t.currency = m.currency
    \\      GROUP BY c.id, c.name, c.ticker) x)
    \\) END
    \\FROM (SELECT 1) one
    \\LEFT JOIN insiders i ON i.id = $1::bigint
    \\LEFT JOIN markets m  ON m.code = i.market
;

/// $1 search term (ticker or name prefix/substring)
pub const search =
    \\WITH q AS (
    \\  SELECT $1::text AS raw,
    \\         '%' || replace(replace(replace(lower($1), '\', '\\'), '%', '\%'), '_', '\_') || '%' AS pat
    \\)
    \\SELECT json_build_object(
    \\  'companies', (SELECT coalesce(json_agg(x), '[]'::json) FROM (
    \\     SELECT c.id, c.name, c.ticker, c.market FROM companies c, q
    \\     WHERE upper(c.ticker) = upper(q.raw) OR lower(c.name) LIKE q.pat
    \\     ORDER BY (upper(c.ticker) = upper(q.raw)) DESC NULLS LAST, length(c.name), c.name
    \\     LIMIT 10) x),
    \\  'insiders', (SELECT coalesce(json_agg(x), '[]'::json) FROM (
    \\     SELECT i.id, i.name, i.market FROM insiders i, q
    \\     WHERE lower(i.name) LIKE q.pat
    \\     ORDER BY length(i.name), i.name
    \\     LIMIT 10) x)
    \\)
;

pub const stats =
    \\SELECT json_build_object(
    \\  'companies',    (SELECT count(*) FROM companies),
    \\  'insiders',     (SELECT count(*) FROM insiders),
    \\  'filings',      (SELECT count(*) FROM filings),
    \\  'transactions', (SELECT count(*) FROM transactions),
    \\  'latest_trade', (SELECT max(trade_date) FROM transactions WHERE trade_date <= current_date),
    \\  'markets', (SELECT coalesce(json_agg(j ORDER BY j.market), '[]'::json) FROM (
    \\     SELECT m.code AS market, m.name, m.currency, m.source,
    \\            max(r.run_date) AS last_day, max(r.finished_at) AS last_run, coalesce(sum(r.filings), 0) AS filings
    \\     FROM markets m LEFT JOIN job_runs r ON r.market = m.code
    \\     GROUP BY m.code, m.name, m.currency, m.source) j)
    \\)
;

/// Markets, for the market switcher.
pub const markets =
    \\SELECT coalesce(json_agg(x ORDER BY x.code), '[]'::json) FROM (
    \\  SELECT m.code, m.name, m.currency, m.source, m.id_label,
    \\         (SELECT count(*) FROM companies c WHERE c.market = m.code) AS companies
    \\  FROM markets m) x
;
