-- Markets and their reporting currency. Aggregates (top buys, summaries)
-- only sum transactions in the market's currency; others still show in feeds.
CREATE TABLE IF NOT EXISTS markets (
    code     TEXT PRIMARY KEY,
    name     TEXT NOT NULL,
    currency TEXT NOT NULL,
    source   TEXT NOT NULL,
    id_label TEXT NOT NULL            -- what companies.external_id is, e.g. 'CIK', 'LEI'
);

INSERT INTO markets (code, name, currency, source, id_label) VALUES
    ('US', 'United States', 'USD', 'SEC EDGAR Form 4', 'CIK'),
    ('SE', 'Sweden', 'SEK', 'Finansinspektionen Insynsregistret', 'LEI')
ON CONFLICT (code) DO UPDATE
    SET name = EXCLUDED.name, currency = EXCLUDED.currency,
        source = EXCLUDED.source, id_label = EXCLUDED.id_label;

-- Existing (US) rows default to USD.
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS currency TEXT NOT NULL DEFAULT 'USD';

-- Trading venue as reported (SE: 'NASDAQ STOCKHOLM AB', 'Utanför handelsplats', ...).
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS venue TEXT;

-- Instrument identifiers (SE reports ISIN per transaction).
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS isin TEXT;

-- True when the trade was made by a closely associated person/entity
-- (spouse, holding company) rather than the insider directly.
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS by_associate BOOLEAN NOT NULL DEFAULT false;

-- True when the trade is part of an incentive / share programme.
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS share_program BOOLEAN NOT NULL DEFAULT false;

CREATE INDEX IF NOT EXISTS filings_market_filed_idx ON filings (market, filed_at);
