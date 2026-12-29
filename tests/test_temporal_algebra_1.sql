-- Tests for sql/05 to sql/08 (projection, selection, union, set difference).
-- Run: psql -X -d <db> -f tests/test_temporal_algebra_1.sql   (seeded database)
-- Uses only temp objects; exits non-zero if any check fails.
-- A case passes when hasil LIKE harapan ('%' matches any text, used for error keywords).
\set ON_ERROR_STOP on
SET search_path = employees_temporal, public;

CREATE TEMP TABLE op_results (ord serial, kasus text, harapan text, hasil text);

-- Runs a query that returns one text value; errors become 'ERROR: message'.
CREATE FUNCTION pg_temp.try_sql(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
DECLARE v text;
BEGIN
    EXECUTE p_sql INTO v;
    RETURN v;
EXCEPTION WHEN OTHERS THEN
    RETURN 'ERROR: ' || SQLERRM;
END $f$;

-- Small relations with known answers. k can be NULL on purpose.
CREATE TEMP TABLE r1 (k text, v int, valid_period daterange);
CREATE TEMP TABLE r2 (k text, v int, valid_period daterange);
INSERT INTO r1 VALUES
    ('a', 1, '[2020-01-01,2020-12-01)'),   -- r2 cuts the middle: 2 pieces
    ('b', 1, '[2020-01-01,2020-06-01)'),   -- r2 covers it: 0 pieces
    ('c', 1, '[2020-01-01,2020-06-01)'),   -- r2 only touches the end: unchanged
    ('d', 1, '[2020-01-01,2020-06-01)'),   -- not in r2: unchanged
    ('e', 1, '[2020-01-01,2020-06-01)'),   -- same k, other v in r2: unchanged
    ('f', 1, '[2020-01-01,)'),             -- open end, r2 cuts the start
    ('g', 1, '[2020-01-01,2020-12-01)'),   -- two overlapping r2 rows
    ('h', 1, '[2020-01-01,2020-03-01)'),   -- adjacent value-equivalent rows stay apart
    ('h', 1, '[2020-03-01,2020-06-01)'),
    ('s', 1, '[2021-01-01,2021-02-01)'),   -- identical row in r2
    (NULL, 1, '[2020-01-01,2020-06-01)'),  -- NULL attribute equals NULL attribute
    ('z', 1, 'empty');                     -- holds at no time: ignored
INSERT INTO r2 VALUES
    ('a', 1, '[2020-03-01,2020-05-01)'),
    ('b', 1, '[2019-01-01,2021-01-01)'),
    ('c', 1, '[2020-06-01,2020-09-01)'),
    ('e', 2, '[2020-01-01,2020-06-01)'),
    ('f', 1, '[2019-01-01,2020-02-01)'),
    ('g', 1, '[2020-02-01,2020-05-01)'),
    ('g', 1, '[2020-04-01,2020-07-01)'),
    ('s', 1, '[2021-01-01,2021-02-01)'),
    (NULL, 1, '[2020-02-01,2020-06-01)'),
    ('x', 9, '[2020-01-01,2020-02-01)'),   -- only in r2: never in r1 - r2
    ('d', 7, NULL);                        -- NULL period: ignored

CREATE FUNCTION pg_temp.diff_of(p_k text) RETURNS text LANGUAGE sql AS $f$
    SELECT coalesce(string_agg(valid_period::text, '; ' ORDER BY valid_period), '(none)')
    FROM temporal_difference('r1', 'r2') AS t(k text, v int, valid_period daterange)
    WHERE k IS NOT DISTINCT FROM p_k $f$;

INSERT INTO op_results (kasus, harapan, hasil) VALUES
    ('D1 cut in the middle gives two rows', '[2020-01-01,2020-03-01); [2020-05-01,2020-12-01)', pg_temp.diff_of('a')),
    ('D2 fully covered gives no row', '(none)', pg_temp.diff_of('b')),
    ('D3 meeting periods do not cut', '[2020-01-01,2020-06-01)', pg_temp.diff_of('c')),
    ('D4 not in r2 is unchanged', '[2020-01-01,2020-06-01)', pg_temp.diff_of('d')),
    ('D5 not value-equivalent is unchanged', '[2020-01-01,2020-06-01)', pg_temp.diff_of('e')),
    ('D6 open end stays open', '[2020-02-01,)', pg_temp.diff_of('f')),
    ('D7 several overlapping rows in r2', '[2020-01-01,2020-02-01); [2020-07-01,2020-12-01)', pg_temp.diff_of('g')),
    ('D8 not coalesced', '[2020-01-01,2020-03-01); [2020-03-01,2020-06-01)', pg_temp.diff_of('h')),
    ('D9 NULL attributes are value-equivalent', '[2020-01-01,2020-02-01)', pg_temp.diff_of(NULL)),
    ('D10 empty period ignored', '(none)', pg_temp.diff_of('z')),
    ('D11 row only in r2 never appears', '(none)', pg_temp.diff_of('x')),
    ('D12 r - r is empty', '0', pg_temp.try_sql($$SELECT count(*) FROM temporal_difference('r1','r1') AS t(k text, v int, valid_period daterange)$$)),
    ('U1 union row count (11 + 10 - 1 identical)', '20', pg_temp.try_sql($$SELECT count(*) FROM temporal_union('r1','r2') AS t(k text, v int, valid_period daterange)$$)),
    ('U2 r union r = r (without the empty row)', '11', pg_temp.try_sql($$SELECT count(*) FROM temporal_union('r1','r1') AS t(k text, v int, valid_period daterange)$$)),
    ('U3 union keeps overlapping periods', '[2020-01-01,2020-12-01); [2020-03-01,2020-05-01)', pg_temp.try_sql($$SELECT string_agg(valid_period::text, '; ' ORDER BY valid_period) FROM temporal_union('r1','r2') AS t(k text, v int, valid_period daterange) WHERE k = 'a'$$)),
    ('P1 projection removes duplicate rows', '1:[2020-01-01,2020-03-01); 1:[2020-01-01,2020-06-01); 1:[2020-01-01,2020-12-01); 1:[2020-01-01,); 1:[2020-03-01,2020-06-01); 1:[2021-01-01,2021-02-01)', pg_temp.try_sql($$SELECT string_agg(v || ':' || valid_period, '; ' ORDER BY valid_period) FROM temporal_projection('r1', ARRAY['v']) AS t(v int, valid_period daterange)$$)),
    ('P2 projection follows the requested order', '1|a', pg_temp.try_sql($$SELECT v || '|' || k FROM temporal_projection('r1', ARRAY['v','k']) AS t(v int, k text, valid_period daterange) WHERE k = 'a'$$)),
    ('P3 unknown attribute rejected', 'ERROR: not a non-timestamp attribute of r1: nope', pg_temp.try_sql($$SELECT count(*) FROM temporal_projection('r1', ARRAY['nope']) AS t(v int, valid_period daterange)$$)),
    ('P4 timestamp attribute rejected', 'ERROR: not a non-timestamp attribute of salaries: from_date', pg_temp.try_sql($$SELECT count(*) FROM temporal_projection('salaries', ARRAY['from_date']) AS t(v date, valid_period daterange)$$)),
    ('P5 empty attribute list rejected', 'ERROR: temporal projection needs at least one attribute', pg_temp.try_sql($$SELECT count(*) FROM temporal_projection('r1', '{}') AS t(valid_period daterange)$$)),
    ('P6 snapshot table rejected', 'ERROR: relation employees is not a valid-time relation%', pg_temp.try_sql($$SELECT count(*) FROM temporal_projection('employees', ARRAY['emp_no']) AS t(e int, valid_period daterange)$$)),
    ('S1 selection keeps the period', 'a [2020-01-01,2020-12-01)', pg_temp.try_sql($$SELECT string_agg(k || ' ' || valid_period, '; ') FROM temporal_selection('r1', 'k = ''a''') AS t(k text, v int, valid_period daterange)$$)),
    ('S2 OR in the predicate stays inside P', '2', pg_temp.try_sql($$SELECT count(*) FROM temporal_selection('r1', 'k = ''a'' OR k = ''b'' OR k = ''z''') AS t(k text, v int, valid_period daterange)$$)),
    ('S3 predicate on the timestamp rejected', 'ERROR: column "valid_period" does not exist', pg_temp.try_sql($$SELECT count(*) FROM temporal_selection('r1', 'valid_period @> DATE ''2020-01-01''') AS t(k text, v int, valid_period daterange)$$)),
    ('S4 blank predicate rejected', 'ERROR: temporal selection needs a predicate', pg_temp.try_sql($$SELECT count(*) FROM temporal_selection('r1', ' ') AS t(k text, v int, valid_period daterange)$$)),
    ('S5 trailing comment in predicate is harmless', '1', pg_temp.try_sql($$SELECT count(*) FROM temporal_selection('r1', 'k = ''a'' -- note') AS t(k text, v int, valid_period daterange)$$)),
    ('C1 union of incompatible relations rejected', 'ERROR: relations dept_emp and salaries are not union-compatible', pg_temp.try_sql($$SELECT count(*) FROM temporal_union('dept_emp','salaries') AS t(e int, d varchar, valid_period daterange)$$)),
    ('C2 difference of incompatible relations rejected', 'ERROR: relations dept_emp and salaries are not union-compatible', pg_temp.try_sql($$SELECT count(*) FROM temporal_difference('dept_emp','salaries') AS t(e int, d varchar, valid_period daterange)$$));


-- Snapshot reducibility: for every date t, the timeslice of the temporal result must equal the
-- ordinary relational operation on the timeslices. R1 checks every boundary date of the small
-- relations and its neighbours (snapshots cannot change anywhere else). R2 uses real data:
-- membership of the first 2000 employees and all managers, on the boundary dates of dept_manager.
CREATE TEMP VIEW s1 AS SELECT emp_no, dept_no, valid_period FROM dept_emp WHERE emp_no <= 12000 OR emp_no IN (SELECT emp_no FROM dept_manager);
CREATE TEMP VIEW s2 AS SELECT emp_no, dept_no, valid_period FROM dept_manager;

CREATE FUNCTION pg_temp.snapshot_violations(p_a regclass, p_b regclass, p_cols text, p_coldef text, p_proj text, p_projdef text, p_pred text)
RETURNS text LANGUAGE plpgsql AS $f$
DECLARE d date; n int := 0; bad int := 0; ok boolean;
BEGIN
    EXECUTE format('CREATE TEMP TABLE o_u AS SELECT * FROM temporal_union(%L,%L) AS t(%s, valid_period daterange)', p_a, p_b, p_coldef);
    EXECUTE format('CREATE TEMP TABLE o_d AS SELECT * FROM temporal_difference(%L,%L) AS t(%s, valid_period daterange)', p_a, p_b, p_coldef);
    EXECUTE format('CREATE TEMP TABLE o_p AS SELECT * FROM temporal_projection(%L,ARRAY[%L]) AS t(%s, valid_period daterange)', p_a, p_proj, p_projdef);
    EXECUTE format('CREATE TEMP TABLE o_s AS SELECT * FROM temporal_selection(%L,%L) AS t(%s, valid_period daterange)', p_a, p_pred, p_coldef);
    FOR d IN EXECUTE format(
        'SELECT DISTINCT x + o FROM (SELECT unnest(ARRAY[lower(valid_period), upper(valid_period)]) x FROM
           (SELECT valid_period FROM %s UNION ALL SELECT valid_period FROM %s) q) b, generate_series(-1,1) o
         WHERE x IS NOT NULL ORDER BY 1 LIMIT 400', p_b, CASE WHEN p_a::text = 'r1' THEN p_a::text ELSE p_b::text END)
    LOOP
        EXECUTE format($q$
          WITH a AS (SELECT DISTINCT %1$s FROM %2$s WHERE valid_period @> $1),
               b AS (SELECT DISTINCT %1$s FROM %3$s WHERE valid_period @> $1),
               e(op, r) AS (
                 SELECT 'u', x::text FROM (SELECT * FROM a UNION SELECT * FROM b) x UNION ALL
                 SELECT 'd', x::text FROM (SELECT * FROM a EXCEPT SELECT * FROM b) x UNION ALL
                 SELECT 'p', x::text FROM (SELECT DISTINCT %4$s FROM a) x UNION ALL
                 SELECT 's', x::text FROM (SELECT * FROM a WHERE %5$s) x),
               g(op, r) AS (
                 SELECT DISTINCT 'u', x::text FROM (SELECT %1$s FROM o_u WHERE valid_period @> $1) x UNION ALL
                 SELECT DISTINCT 'd', x::text FROM (SELECT %1$s FROM o_d WHERE valid_period @> $1) x UNION ALL
                 SELECT DISTINCT 'p', x::text FROM (SELECT %4$s FROM o_p WHERE valid_period @> $1) x UNION ALL
                 SELECT DISTINCT 's', x::text FROM (SELECT %1$s FROM o_s WHERE valid_period @> $1) x)
          SELECT NOT EXISTS (SELECT * FROM e EXCEPT SELECT * FROM g) AND NOT EXISTS (SELECT * FROM g EXCEPT SELECT * FROM e)$q$,
          p_cols, p_a, p_b, p_proj, p_pred) INTO ok USING d;
        n := n + 1;
        IF NOT ok THEN bad := bad + 1; END IF;
    END LOOP;
    DROP TABLE o_u, o_d, o_p, o_s;
    RETURN CASE WHEN n < 20 THEN 'too few dates: ' || n ELSE bad || ' violations' END;
END $f$;

INSERT INTO op_results (kasus, harapan, hasil) VALUES
    ('R1 snapshot reducibility, small relations', '0 violations', pg_temp.snapshot_violations('r1','r2','k, v','k text, v int','v','v int','v = 1 AND k > ''b''')),
    ('R2 snapshot reducibility, dept_emp and dept_manager', '0 violations', pg_temp.snapshot_violations('s1','s2','emp_no, dept_no','emp_no int, dept_no varchar','dept_no','dept_no varchar','dept_no IN (''d004'',''d005'')'));

SELECT kasus, harapan, hasil, hasil LIKE harapan AS lulus FROM op_results ORDER BY ord;

DO $$
DECLARE n int;
BEGIN
    SELECT count(*) INTO n FROM op_results WHERE (hasil LIKE harapan) IS NOT TRUE;
    IF n > 0 THEN
        RAISE EXCEPTION 'test_temporal_algebra_1: % check(s) failed', n;
    END IF;
END $$;
