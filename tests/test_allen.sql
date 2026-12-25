-- Tests for sql/04_allen_relationships.sql. Run: psql -X -d <db> -f tests/test_allen.sql
-- Uses only temp objects; exits non-zero if any check fails.
\set ON_ERROR_STOP on
SET search_path = employees_temporal, public;

CREATE TEMP TABLE allen_cases (kasus text, a daterange, b daterange, harapan text);
INSERT INTO allen_cases VALUES
    ('before', '[2020-01-01,2020-02-01)', '[2020-03-01,2020-04-01)', 'before'),
    ('after', '[2020-03-01,2020-04-01)', '[2020-01-01,2020-02-01)', 'after'),
    ('meets', '[2020-01-01,2020-02-01)', '[2020-02-01,2020-03-01)', 'meets'),
    ('met_by', '[2020-02-01,2020-03-01)', '[2020-01-01,2020-02-01)', 'met_by'),
    ('overlaps', '[2020-01-01,2020-03-01)', '[2020-02-01,2020-04-01)', 'overlaps'),
    ('overlapped_by', '[2020-02-01,2020-04-01)', '[2020-01-01,2020-03-01)', 'overlapped_by'),
    ('starts', '[2020-01-01,2020-02-01)', '[2020-01-01,2020-03-01)', 'starts'),
    ('started_by', '[2020-01-01,2020-03-01)', '[2020-01-01,2020-02-01)', 'started_by'),
    ('during', '[2020-02-01,2020-03-01)', '[2020-01-01,2020-04-01)', 'during'),
    ('contains', '[2020-01-01,2020-04-01)', '[2020-02-01,2020-03-01)', 'contains'),
    ('finishes', '[2020-02-01,2020-03-01)', '[2020-01-01,2020-03-01)', 'finishes'),
    ('finished_by', '[2020-01-01,2020-03-01)', '[2020-02-01,2020-03-01)', 'finished_by'),
    ('equals', '[2020-01-01,2020-03-01)', '[2020-01-01,2020-03-01)', 'equals'),
    ('edge: adjacent is meets, not before', '[2019-01-01,2020-01-01)', '[2020-01-01,2021-01-01)', 'meets'),
    ('edge: both unbounded upper', '[2020-01-01,)', '[2021-01-01,)', 'finished_by'),
    ('edge: a unbounded upper, b bounded', '[2020-01-01,)', '[2021-01-01,2022-01-01)', 'contains'),
    ('edge: b unbounded upper, a bounded', '[2021-01-01,2022-01-01)', '[2020-01-01,)', 'during'),
    ('edge: unbounded lower meets', '(,2020-01-01)', '[2020-01-01,2021-01-01)', 'meets'),
    ('edge: unbounded lower starts', '(,2020-01-01)', '(,2021-01-01)', 'starts'),
    ('edge: fully unbounded equals', '(,)', '(,)', 'equals'),
    ('edge: identical ranges', '[2020-05-05,2020-06-06)', '[2020-05-05,2020-06-06)', 'equals'),
    ('edge: explicit infinity equals NULL upper', '[2020-01-01,infinity)', '[2021-01-01,)', 'finished_by');

CREATE FUNCTION pg_temp.npred(a daterange, b daterange) RETURNS int
LANGUAGE sql AS $$
    SELECT (allen_before(a,b))::int + allen_after(a,b)::int + allen_meets(a,b)::int
         + allen_met_by(a,b)::int + allen_overlaps(a,b)::int + allen_overlapped_by(a,b)::int
         + allen_starts(a,b)::int + allen_started_by(a,b)::int + allen_during(a,b)::int
         + allen_contains(a,b)::int + allen_finishes(a,b)::int + allen_finished_by(a,b)::int
         + allen_equals(a,b)::int $$;

CREATE FUNCTION pg_temp.inverse(r text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE r
        WHEN 'before' THEN 'after' WHEN 'after' THEN 'before'
        WHEN 'meets' THEN 'met_by' WHEN 'met_by' THEN 'meets'
        WHEN 'overlaps' THEN 'overlapped_by' WHEN 'overlapped_by' THEN 'overlaps'
        WHEN 'starts' THEN 'started_by' WHEN 'started_by' THEN 'starts'
        WHEN 'during' THEN 'contains' WHEN 'contains' THEN 'during'
        WHEN 'finishes' THEN 'finished_by' WHEN 'finished_by' THEN 'finishes'
        ELSE r END $$;

CREATE FUNCTION pg_temp.try_relation(a daterange, b daterange) RETURNS text
LANGUAGE plpgsql AS $$
BEGIN
    RETURN allen_relation(a, b);
EXCEPTION WHEN OTHERS THEN
    RETURN 'ERROR: ' || SQLERRM;
END $$;

CREATE TEMP TABLE allen_results (ord serial, kasus text, harapan text, hasil text, lulus boolean);

INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT kasus, harapan, allen_relation(a, b),
       allen_relation(a, b) = harapan AND pg_temp.npred(a, b) = 1
FROM allen_cases;

-- Adjacent ranges must not be "before".
INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT 'adjacent: allen_before is false', 'false', allen_before(a, b)::text, NOT allen_before(a, b)
FROM allen_cases WHERE kasus = 'meets';

-- Empty range is rejected (either side).
INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT 'empty range as a', 'ERROR: ...empty ranges...', r, r LIKE 'ERROR: %empty ranges%'
FROM pg_temp.try_relation('empty'::daterange, '[2020-01-01,2020-02-01)') AS r;
INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT 'empty range as b', 'ERROR: ...empty ranges...', r, r LIKE 'ERROR: %empty ranges%'
FROM pg_temp.try_relation('[2020-01-01,2020-02-01)', 'empty'::daterange) AS r;

-- STRICT: NULL input gives NULL.
INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT 'NULL input is STRICT', 'NULL', coalesce(allen_relation(NULL, '[2020-01-01,2020-02-01)'), 'NULL'),
       allen_relation(NULL, '[2020-01-01,2020-02-01)') IS NULL
       AND allen_relation('[2020-01-01,2020-02-01)', NULL) IS NULL;

-- Exhaustive grid: bounds in {NULL, d1..d5}, all non-empty ranges, all ordered pairs.
CREATE TEMP TABLE grid_ranges AS
SELECT daterange(l, u) AS r
FROM (VALUES (NULL::date), ('2020-01-01'), ('2020-02-01'), ('2020-03-01'), ('2020-04-01'), ('2020-05-01')) lo(l),
     (VALUES (NULL::date), ('2020-01-01'), ('2020-02-01'), ('2020-03-01'), ('2020-04-01'), ('2020-05-01')) up(u)
WHERE l IS NULL OR u IS NULL OR l < u;

INSERT INTO allen_results (kasus, harapan, hasil, lulus)
WITH pairs AS (
    SELECT x.r AS a, y.r AS b FROM grid_ranges x CROSS JOIN grid_ranges y
), bad AS (
    SELECT 1 FROM pairs
    WHERE pg_temp.npred(a, b) <> 1
       OR allen_relation(a, b) IS NULL
       OR allen_relation(b, a) <> pg_temp.inverse(allen_relation(a, b))
)
SELECT 'exhaustive grid ' || (SELECT count(*) FROM pairs) || ' pairs', '0 violations',
       (SELECT count(*) FROM bad) || ' violations', (SELECT count(*) FROM bad) = 0;

-- A range starting at infinity is non-empty in PostgreSQL but has no length: rejected.
INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT 'zero-length range at infinity', 'ERROR: ...zero-length...', r, r LIKE 'ERROR: %zero-length%'
FROM pg_temp.try_relation('[2020-01-01,)', '[infinity,)') AS r;

-- All 15 functions are IMMUTABLE.
INSERT INTO allen_results (kasus, harapan, hasil, lulus)
SELECT 'immutable functions', '15', count(*)::text, count(*) = 15
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'employees_temporal'
  AND (p.proname LIKE 'allen\_%') AND p.provolatile = 'i';

SELECT kasus, harapan, hasil, lulus FROM allen_results ORDER BY ord;

DO $$
DECLARE n int;
BEGIN
    SELECT count(*) INTO n FROM allen_results WHERE NOT lulus OR lulus IS NULL;
    IF n > 0 THEN
        RAISE EXCEPTION 'test_allen: % check(s) failed', n;
    END IF;
END $$;
