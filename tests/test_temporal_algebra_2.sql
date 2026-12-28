\set ON_ERROR_STOP on
\pset pager off
SET search_path = employees_temporal, public;

CREATE TEMP TABLE results (no serial, kasus text, harapan text, hasil text);

CREATE FUNCTION pg_temp.try_query(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
DECLARE v text;
BEGIN
    EXECUTE p_sql INTO v;
    RETURN v;
EXCEPTION WHEN OTHERS THEN
    RETURN 'ERROR: ' || SQLERRM;
END $f$;

CREATE TEMP TABLE fakta (k text, v int, valid_period daterange);
INSERT INTO fakta VALUES
    ('adjacent', 1, '[2020-01-01,2020-02-01)'), ('adjacent', 1, '[2020-02-01,2020-03-01)'),
    ('overlap', 1, '[2020-01-01,2020-03-01)'), ('overlap', 1, '[2020-02-01,2020-04-01)'),
    ('contained', 1, '[2020-01-01,2020-12-01)'), ('contained', 1, '[2020-03-01,2020-04-01)'),
    ('gap', 1, '[2020-01-01,2020-02-01)'), ('gap', 1, '[2020-02-02,2020-03-01)'),
    ('unbounded', 1, '[2020-01-01,2020-02-01)'), ('unbounded', 1, '[2020-02-01,)'),
    ('other value', 1, '[2020-01-01,2020-02-01)'), ('other value', 2, '[2020-02-01,2020-03-01)'),
    ('chain', 1, '[2020-03-01,2020-04-01)'), ('chain', 1, '[2020-01-01,2020-02-01)'),
    ('chain', 1, '[2020-02-01,2020-03-01)'),
    ('duplicate', 1, '[2020-01-01,2020-02-01)'), ('duplicate', 1, '[2020-01-01,2020-02-01)');

CREATE FUNCTION pg_temp.merged(p_k text) RETURNS text LANGUAGE sql AS $f$
    SELECT string_agg((data->>'v') || '=' || valid_period::text, '; '
                      ORDER BY lower(valid_period), data->>'v')
    FROM temporal_coalesce(format('SELECT v, valid_period FROM pg_temp.fakta WHERE k = %L', p_k))
$f$;

INSERT INTO results (kasus, harapan, hasil) VALUES
    ('C1 adjacent merged', '1=[2020-01-01,2020-03-01)', pg_temp.merged('adjacent')),
    ('C2 overlapping merged', '1=[2020-01-01,2020-04-01)', pg_temp.merged('overlap')),
    ('C3 contained absorbed', '1=[2020-01-01,2020-12-01)', pg_temp.merged('contained')),
    ('C4 one day gap kept', '1=[2020-01-01,2020-02-01); 1=[2020-02-02,2020-03-01)', pg_temp.merged('gap')),
    ('C5 unbounded end', '1=[2020-01-01,)', pg_temp.merged('unbounded')),
    ('C6 different values not merged', '1=[2020-01-01,2020-02-01); 2=[2020-02-01,2020-03-01)', pg_temp.merged('other value')),
    ('C7 unordered chain', '1=[2020-01-01,2020-04-01)', pg_temp.merged('chain')),
    ('C8 duplicate rows', '1=[2020-01-01,2020-02-01)', pg_temp.merged('duplicate'));

INSERT INTO results (kasus, harapan, hasil)
WITH source AS (
    SELECT emp_no, from_date, COALESCE(to_date, 'infinity') AS to_date
    FROM salaries WHERE emp_no BETWEEN 10001 AND 10200
), marked AS (
    SELECT *, CASE WHEN from_date <= max(to_date) OVER (
                  PARTITION BY emp_no ORDER BY from_date
                  ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING)
              THEN 0 ELSE 1 END AS new_island
    FROM source
), islands AS (
    SELECT *, sum(new_island) OVER (PARTITION BY emp_no ORDER BY from_date) AS island FROM marked
), expected AS (
    SELECT emp_no, daterange(min(from_date), NULLIF(max(to_date), 'infinity')) AS valid_period
    FROM islands GROUP BY emp_no, island
), actual AS (
    SELECT (data->>'emp_no')::int AS emp_no, valid_period
    FROM temporal_coalesce(
        'SELECT emp_no, valid_period FROM salaries WHERE emp_no BETWEEN 10001 AND 10200')
)
SELECT 'C9 matches gaps-and-islands, 200 employees', '0', count(*)::text
FROM ((TABLE expected EXCEPT TABLE actual) UNION ALL (TABLE actual EXCEPT TABLE expected)) diff;

INSERT INTO results (kasus, harapan, hasil) VALUES
    ('C10 from_date and to_date ignored', '{"title": "Engineer", "emp_no": 10004}',
     (SELECT data::text FROM temporal_coalesce('SELECT * FROM titles WHERE emp_no = 10004')
      WHERE data->>'title' = 'Engineer')),
    ('C11 missing valid_period rejected', 'ERROR: column q.valid_period does not exist',
     pg_temp.try_query($$SELECT data FROM temporal_coalesce('SELECT 1 AS a')$$));

CREATE TEMP TABLE kiri (id int, a text, valid_period daterange);
CREATE TEMP TABLE kanan (id int, b text, valid_period daterange);
INSERT INTO kiri VALUES (1, 'a', '[2020-01-01,2020-06-01)'), (2, 'a', '[2020-01-01,2020-02-01)'),
                        (3, 'a', '[2020-01-01,)'), (4, 'a', '[2020-01-01,2020-02-01)');
INSERT INTO kanan VALUES (1, 'b', '[2020-03-01,2020-09-01)'), (2, 'b', '[2020-02-01,2020-03-01)'),
                         (3, 'b', '[2021-01-01,)'), (5, 'b', '[2020-01-01,2020-02-01)');

CREATE FUNCTION pg_temp.joined(p_id int) RETURNS text LANGUAGE sql AS $f$
    SELECT coalesce(string_agg(valid_period::text, '; '), '(none)')
    FROM temporal_join(format('SELECT * FROM pg_temp.kiri WHERE id = %s', p_id),
                       'SELECT * FROM pg_temp.kanan', ARRAY['id'])
$f$;

INSERT INTO results (kasus, harapan, hasil) VALUES
    ('J1 intersection of overlapping periods', '[2020-03-01,2020-06-01)', pg_temp.joined(1)),
    ('J2 adjacent periods do not join', '(none)', pg_temp.joined(2)),
    ('J3 both unbounded', '[2021-01-01,)', pg_temp.joined(3)),
    ('J4 no matching key', '(none)', pg_temp.joined(4)),
    ('J5 empty key list rejected', 'ERROR: temporal_join needs at least one join key',
     pg_temp.try_query($$SELECT valid_period FROM temporal_join('SELECT 1', 'SELECT 1', '{}')$$));

INSERT INTO results (kasus, harapan, hasil)
WITH j AS (
    SELECT (left_data->>'emp_no')::int AS emp_no, (left_data->>'salary')::int AS salary,
           right_data->>'title' AS title, valid_period
    FROM temporal_join('SELECT * FROM salaries WHERE emp_no BETWEEN 10001 AND 10100',
                       'SELECT * FROM titles WHERE emp_no BETWEEN 10001 AND 10100',
                       ARRAY['emp_no'])
), points AS (
    SELECT from_date AS d FROM salaries WHERE emp_no BETWEEN 10001 AND 10100
    UNION SELECT from_date FROM titles WHERE emp_no BETWEEN 10001 AND 10100
    UNION SELECT to_date - 1 FROM salaries WHERE emp_no BETWEEN 10001 AND 10100 AND to_date IS NOT NULL
), sliced AS (
    SELECT p.d, j.emp_no, j.salary, j.title FROM points p JOIN j ON j.valid_period @> p.d
), expected AS (
    SELECT p.d, s.emp_no, s.salary, t.title::text AS title
    FROM points p
    CROSS JOIN LATERAL salaries_timeslice(p.d) s
    JOIN titles t ON t.emp_no = s.emp_no AND t.valid_period @> p.d
    WHERE s.emp_no BETWEEN 10001 AND 10100
)
SELECT 'J6 snapshot reducibility, 100 employees', '0', count(*)::text
FROM ((TABLE expected EXCEPT ALL TABLE sliced) UNION ALL (TABLE sliced EXCEPT ALL TABLE expected)) diff;

INSERT INTO results (kasus, harapan, hasil) VALUES
    ('T1 last day of a period', '60117',
     (SELECT salary::text FROM salaries_timeslice('1987-06-25') WHERE emp_no = 10001)),
    ('T2 upper bound excluded', '62102',
     (SELECT salary::text FROM salaries_timeslice('1987-06-26') WHERE emp_no = 10001)),
    ('T3 before first period', '0',
     (SELECT count(*)::text FROM salaries_timeslice('1986-06-25') WHERE emp_no = 10001)),
    ('T4 open-ended row', '88958',
     (SELECT salary::text FROM salaries_timeslice('2030-01-01') WHERE emp_no = 10001)),
    ('T5 title at date', 'Engineer',
     (SELECT title FROM titles_timeslice('1990-01-01') WHERE emp_no = 10004)),
    ('T6 department before move', 'd004',
     (SELECT dept_no FROM dept_emp_timeslice('2000-06-25') WHERE emp_no = 10010)),
    ('T7 department after move', 'd006',
     (SELECT dept_no FROM dept_emp_timeslice('2000-06-26') WHERE emp_no = 10010)),
    ('T8 one manager per department', 't',
     (SELECT (count(*) = count(DISTINCT dept_no) AND count(*) > 0)::text::char(1)
      FROM dept_manager_timeslice('1995-01-01'))),
    ('T9 combined state of manager', 'd004 manager=true',
     (SELECT dept_no || ' manager=' || is_manager FROM employee_timeslice('1990-01-01')
      WHERE emp_no = 110344)),
    ('T10 combined state after manager period', 'd004 manager=false',
     (SELECT dept_no || ' manager=' || is_manager FROM employee_timeslice('1993-01-01')
      WHERE emp_no = 110344)),
    ('T11 NULL date gives no rows', '0', (SELECT count(*)::text FROM employee_timeslice(NULL)));

SELECT no, kasus, harapan, hasil, hasil IS NOT DISTINCT FROM harapan AS lulus
FROM results ORDER BY no;

DO $$
DECLARE n int;
BEGIN
    SELECT count(*) INTO n FROM results WHERE hasil IS DISTINCT FROM harapan;
    IF n > 0 THEN
        RAISE EXCEPTION 'test_temporal_algebra_2: % check(s) failed', n;
    END IF;
END $$;
