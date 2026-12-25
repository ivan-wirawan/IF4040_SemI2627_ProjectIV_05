-- Allen interval relations over daterange | PostgreSQL 18+
-- Ranges are half-open [lower, upper). A NULL lower bound is read as -infinity
-- and a NULL upper bound as +infinity, so open-ended periods compare correctly.
-- Relations are written as explicit comparisons on endpoints, never with the
-- range operators << >> -|-. Empty ranges are rejected with an exception.
-- The function names and signatures below are a contract for Anggota 3/4.
-- Re-runnable; no DROP and no CASCADE.
\set ON_ERROR_STOP on
BEGIN;

CREATE OR REPLACE FUNCTION employees_temporal.allen_endpoints(
    a daterange, b daterange,
    OUT s1 date, OUT e1 date, OUT s2 date, OUT e2 date)
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$
BEGIN
    IF isempty(a) OR isempty(b) THEN
        RAISE EXCEPTION 'Allen relations are undefined for empty ranges (a=%, b=%)', a, b;
    END IF;
    s1 := COALESCE(lower(a), '-infinity'::date);
    e1 := COALESCE(upper(a), 'infinity'::date);
    s2 := COALESCE(lower(b), '-infinity'::date);
    e2 := COALESCE(upper(b), 'infinity'::date);
    -- e.g. [infinity,) is non-empty for PostgreSQL but has no length on the time line.
    IF s1 >= e1 OR s2 >= e2 THEN
        RAISE EXCEPTION 'Allen relations are undefined for zero-length ranges at infinity (a=%, b=%)', a, b;
    END IF;
END;
$$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_before(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT e1 < s2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_after(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT e2 < s1 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_meets(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT e1 = s2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_met_by(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT e2 = s1 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_overlaps(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s1 < s2 AND s2 < e1 AND e1 < e2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_overlapped_by(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s2 < s1 AND s1 < e2 AND e2 < e1 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_starts(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s1 = s2 AND e1 < e2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_started_by(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s1 = s2 AND e2 < e1 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_during(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s2 < s1 AND e1 < e2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_contains(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s1 < s2 AND e2 < e1 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_finishes(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s2 < s1 AND e1 = e2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_finished_by(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s1 < s2 AND e1 = e2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_equals(a daterange, b daterange)
RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$ SELECT s1 = s2 AND e1 = e2 FROM employees_temporal.allen_endpoints(a, b) $$;

CREATE OR REPLACE FUNCTION employees_temporal.allen_relation(a daterange, b daterange)
RETURNS text
LANGUAGE plpgsql IMMUTABLE STRICT PARALLEL SAFE
SET search_path = employees_temporal, public
AS $$
DECLARE
    rel text;
BEGIN
    rel := CASE
        WHEN employees_temporal.allen_before(a, b) THEN 'before'
        WHEN employees_temporal.allen_after(a, b) THEN 'after'
        WHEN employees_temporal.allen_meets(a, b) THEN 'meets'
        WHEN employees_temporal.allen_met_by(a, b) THEN 'met_by'
        WHEN employees_temporal.allen_overlaps(a, b) THEN 'overlaps'
        WHEN employees_temporal.allen_overlapped_by(a, b) THEN 'overlapped_by'
        WHEN employees_temporal.allen_starts(a, b) THEN 'starts'
        WHEN employees_temporal.allen_started_by(a, b) THEN 'started_by'
        WHEN employees_temporal.allen_during(a, b) THEN 'during'
        WHEN employees_temporal.allen_contains(a, b) THEN 'contains'
        WHEN employees_temporal.allen_finishes(a, b) THEN 'finishes'
        WHEN employees_temporal.allen_finished_by(a, b) THEN 'finished_by'
        WHEN employees_temporal.allen_equals(a, b) THEN 'equals'
        ELSE NULL
    END;
    IF rel IS NULL THEN
        RAISE EXCEPTION 'No Allen relation matched for % and %', a, b;
    END IF;
    RETURN rel;
END;
$$;

COMMENT ON FUNCTION employees_temporal.allen_relation(daterange, daterange) IS
'Name of the single Allen relation of range a with respect to range b (13 possible values). Half-open ranges, NULL bound = infinity, empty ranges raise an error.';

COMMIT;
