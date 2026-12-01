-- Core schema shared by all markets.
-- Each market job writes rows tagged with its market code ('US', 'SE', 'DK', ...).

CREATE TABLE IF NOT EXISTS companies (
    id          BIGSERIAL PRIMARY KEY,
    market      TEXT        NOT NULL,
    external_id TEXT        NOT NULL,          -- US: SEC CIK (no leading zeros)
    name        TEXT        NOT NULL,
    ticker      TEXT,
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (market, external_id)
);
CREATE INDEX IF NOT EXISTS companies_ticker_idx ON companies (upper(ticker));
CREATE INDEX IF NOT EXISTS companies_name_idx ON companies (lower(name) text_pattern_ops);

CREATE TABLE IF NOT EXISTS insiders (
    id          BIGSERIAL PRIMARY KEY,
    market      TEXT NOT NULL,
    external_id TEXT NOT NULL,                 -- US: reporting owner CIK
    name        TEXT NOT NULL,
    UNIQUE (market, external_id)
);
CREATE INDEX IF NOT EXISTS insiders_name_idx ON insiders (lower(name) text_pattern_ops);

CREATE TABLE IF NOT EXISTS filings (
    id               BIGSERIAL PRIMARY KEY,
    market           TEXT        NOT NULL,
    accession        TEXT        NOT NULL,     -- US: SEC accession number
    company_id       BIGINT      NOT NULL REFERENCES companies (id),
    form_type        TEXT        NOT NULL,     -- US: '4' or '4/A'
    filed_at         TIMESTAMPTZ,
    period_of_report DATE,
    url              TEXT,
    is_10b5_1        BOOLEAN     NOT NULL DEFAULT false, -- pre-planned trading plan
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (market, accession)
);
CREATE INDEX IF NOT EXISTS filings_company_idx ON filings (company_id, filed_at DESC);

-- All reporting owners on a filing, with their relationship to the issuer.
CREATE TABLE IF NOT EXISTS filing_owners (
    filing_id        BIGINT  NOT NULL REFERENCES filings (id) ON DELETE CASCADE,
    insider_id       BIGINT  NOT NULL REFERENCES insiders (id),
    is_director      BOOLEAN NOT NULL DEFAULT false,
    is_officer       BOOLEAN NOT NULL DEFAULT false,
    is_ten_pct_owner BOOLEAN NOT NULL DEFAULT false,
    is_other         BOOLEAN NOT NULL DEFAULT false,
    officer_title    TEXT,
    PRIMARY KEY (filing_id, insider_id)
);
CREATE INDEX IF NOT EXISTS filing_owners_insider_idx ON filing_owners (insider_id);

CREATE TABLE IF NOT EXISTS transactions (
    id                BIGSERIAL PRIMARY KEY,
    filing_id         BIGINT  NOT NULL REFERENCES filings (id) ON DELETE CASCADE,
    seq               INT     NOT NULL,         -- position within the filing
    company_id        BIGINT  NOT NULL REFERENCES companies (id),
    insider_id        BIGINT  NOT NULL REFERENCES insiders (id), -- first reporting owner
    security_title    TEXT,
    trade_date        DATE,
    -- US Form 4 codes: P = open-market purchase, S = open-market sale,
    -- A = grant/award, M = option exercise, F = tax withholding, G = gift, ...
    code              TEXT    NOT NULL,
    acquired_disposed CHAR(1),                  -- 'A' acquired / 'D' disposed
    shares            NUMERIC,
    price             NUMERIC,
    value             NUMERIC GENERATED ALWAYS AS (shares * price) STORED,
    shares_after      NUMERIC,
    ownership         CHAR(1),                  -- 'D' direct / 'I' indirect
    is_derivative     BOOLEAN NOT NULL DEFAULT false,
    UNIQUE (filing_id, seq)
);
CREATE INDEX IF NOT EXISTS transactions_date_idx ON transactions (trade_date DESC);
CREATE INDEX IF NOT EXISTS transactions_code_date_idx ON transactions (code, trade_date DESC) WHERE NOT is_derivative;
CREATE INDEX IF NOT EXISTS transactions_company_idx ON transactions (company_id, trade_date DESC);
CREATE INDEX IF NOT EXISTS transactions_insider_idx ON transactions (insider_id, trade_date DESC);

-- Which source days each market job has fully processed.
CREATE TABLE IF NOT EXISTS job_runs (
    market      TEXT        NOT NULL,
    run_date    DATE        NOT NULL,
    status      TEXT        NOT NULL,           -- 'done' | 'no_index'
    filings     INT         NOT NULL DEFAULT 0,
    finished_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (market, run_date)
);
