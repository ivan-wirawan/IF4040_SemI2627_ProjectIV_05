-- Anggota 2 | Tests for temporal DML (sql/03_temporal_dml.sql); run with psql on a seeded database.
-- Each DML case runs inside BEGIN/ROLLBACK, so the data is never changed.
-- hasil is '<return value or ERROR: message> | <history window after the call>'.
-- A case passes when hasil LIKE harapan. In harapan, '%' matches any text (used to match an
-- error keyword) and '_' matches any one character, including itself, so exact strings still pass.
\set ON_ERROR_STOP on
SET search_path = employees_temporal, public;

CREATE TEMP TABLE test_result (no serial, kasus text, harapan text, hasil text);

CREATE FUNCTION pg_temp.try_sql(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
DECLARE v text;
BEGIN
    EXECUTE p_sql INTO v;
    RETURN v;
EXCEPTION WHEN OTHERS THEN
    RETURN 'ERROR: ' || SQLERRM;
END $f$;

CREATE FUNCTION pg_temp.hist(p_table text, p_emp int, p_lo date, p_hi date) RETURNS text LANGUAGE plpgsql AS $f$
DECLARE
    v_col text := CASE p_table WHEN 'salaries' THEN 'salary' WHEN 'titles' THEN 'title' WHEN 'dept_emp' THEN 'dept_no' END;
    v text;
BEGIN
    EXECUTE format(
        'SELECT string_agg(valid_period::text || ''='' || %I::text, ''; '' ORDER BY from_date)
         FROM employees_temporal.%I WHERE emp_no = $1 AND valid_period && daterange($2, $3)', v_col, p_table)
    INTO v USING p_emp, p_lo, p_hi;
    RETURN coalesce(v, '(none)');
END $f$;

-- Fixtures: baseline data is as assumed
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-F1 salaries 10001 first rows', '[1986-06-26,1987-06-26)=60117; [1987-06-26,1988-06-25)=62102', pg_temp.hist('salaries', 10001, '1986-06-26', '1988-06-25'));
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-F2 salaries 10001 nothing before first row', '(none)', pg_temp.hist('salaries', 10001, '1900-01-01', '1986-06-26'));
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-F3 salaries 10001 last rows, open-ended', '[2001-06-22,2002-06-22)=85097; [2002-06-22,)=88958', pg_temp.hist('salaries', 10001, '2001-06-22', '2010-01-01'));
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-F1 titles 10004 history', '[1986-12-01,1995-12-01)=Engineer; [1995-12-01,)=Senior Engineer', pg_temp.hist('titles', 10004, '1900-01-01', '2100-01-01'));
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-F1 dept_emp 10010 history', '[1996-11-24,2000-06-26)=d004; [2000-06-26,)=d006', pg_temp.hist('dept_emp', 10010, '1900-01-01', '2100-01-01'));
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-F2 dept_emp 110344 history', '[1985-11-22,)=d004', pg_temp.hist('dept_emp', 110344, '1900-01-01', '2100-01-01'));
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-F3 dept_manager 110344 period', '[1988-09-09,1992-08-02)', (SELECT string_agg(valid_period::text, '; ') FROM dept_manager WHERE emp_no = 110344 AND dept_no = 'd004'));

-- Salaries (emp 10001)

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_insert(10001, 50000, '1985-01-01', '1986-06-26')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-I1 insert free period before first row', '1 | [1985-01-01,1986-06-26)=50000; [1986-06-26,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_insert(10001, 50000, '1986-01-01', '1986-07-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-I2 insert overlapping rejected', 'ERROR:%overlap%| [1986-06-26,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_insert(10001, 50000, '1985-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-I3 insert invalid period (to = from)', 'ERROR:%invalid period%| [1986-06-26,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_insert(10001, 50000, NULL, '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-I4 insert NULL from rejected', 'ERROR:%invalid period%| [1986-06-26,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1986-06-26', '1987-06-26')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-01-01', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U1 update full row (exact bounds)', '1 | [1986-06-26,1987-06-26)=70000', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1986-01-01', '1986-12-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-01-01', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U2 update cut start', '1 | [1986-06-26,1986-12-01)=70000; [1986-12-01,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1987-01-01', '1987-06-26')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U3 update cut end', '1 | [1986-06-26,1987-01-01)=60117; [1987-01-01,1987-06-26)=70000', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1987-01-01', '1987-03-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U4 update split middle (3 rows)', '1 | [1986-06-26,1987-01-01)=60117; [1987-01-01,1987-03-01)=70000; [1987-03-01,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1987-01-01', '1988-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1988-06-25') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U5 update spanning two rows', '2 | [1986-06-26,1987-01-01)=60117; [1987-01-01,1987-06-26)=70000; [1987-06-26,1988-01-01)=70000; [1988-01-01,1988-06-25)=62102', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 90000, '2003-01-01', '2004-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '2002-01-01', '2005-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U6 update open-ended row, bounded period', '1 | [2001-06-22,2002-06-22)=85097; [2002-06-22,2003-01-01)=88958; [2003-01-01,2004-01-01)=90000; [2004-01-01,)=88958', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 90000, '2003-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '2002-06-22', '2005-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U7 update with p_to NULL', '1 | [2002-06-22,2003-01-01)=88958; [2003-01-01,)=90000', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1980-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1980-01-01', '1985-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U8 update touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 60117, '1987-01-01', '1987-03-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U9 update same value, no coalescing', '1 | [1986-06-26,1987-01-01)=60117; [1987-01-01,1987-03-01)=60117; [1987-03-01,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1987-03-01', '1987-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U10 update invalid period rejected', 'ERROR:%invalid period%| [1986-06-26,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '1986-06-26', '1987-06-26')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-01-01', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D1 delete full row', '1 | (none)', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '1986-01-01', '1986-12-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-01-01', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D2 delete cut start', '1 | [1986-12-01,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '1987-01-01', '1987-06-26')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D3 delete cut end', '1 | [1986-06-26,1987-01-01)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '1987-01-01', '1987-03-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D4 delete split middle (2 rows)', '1 | [1986-06-26,1987-01-01)=60117; [1987-03-01,1987-06-26)=60117', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '1987-01-01', '1988-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1988-06-25') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D5 delete spanning two rows', '2 | [1986-06-26,1987-01-01)=60117; [1988-01-01,1988-06-25)=62102', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '2003-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '2002-06-22', '2005-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D6 delete open-ended (p_to NULL)', '1 | [2002-06-22,2003-01-01)=88958', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '1980-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1980-01-01', '1985-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D7 delete touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_delete(10001, '2003-01-01', '2004-01-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '2002-01-01', '2005-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-D8 delete bounded period inside open-ended row', '1 | [2001-06-22,2002-06-22)=85097; [2002-06-22,2003-01-01)=88958; [2004-01-01,)=88958', :'ret' || ' | ' || :'state');
-- Make a gap [1987-01-01,1987-03-01) first, then update across it: the gap must stay a gap.
BEGIN;
SELECT salaries_temporal_delete(10001, '1987-01-01', '1987-03-01');
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, '1986-12-01', '1987-04-01')$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '1986-06-26', '1987-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U11 update across a gap keeps the gap', '2 | [1986-06-26,1986-12-01)=60117; [1986-12-01,1987-01-01)=70000; [1987-03-01,1987-04-01)=70000; [1987-04-01,1987-06-26)=60117', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT salaries_temporal_update(10001, 70000, 'infinity', NULL)$$) AS ret \gset
SELECT pg_temp.hist('salaries', 10001, '2002-01-01', '2100-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('S-U12 update with infinite p_from rejected', 'ERROR:%invalid period%| [2001-06-22,2002-06-22)=85097; [2002-06-22,)=88958', :'ret' || ' | ' || :'state');

-- Titles (emp 10004)

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_insert(10004, 'Intern', '1985-01-01', '1986-12-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-I1 insert free period before first row', '1 | [1985-01-01,1986-12-01)=Intern; [1986-12-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_insert(10004, 'Intern', '1986-01-01', '1987-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-I2 insert overlapping rejected', 'ERROR:%overlap%| [1986-12-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_insert(10004, 'Intern', '1990-01-01', '1989-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1989-01-01', '1991-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-I3 insert invalid period (to < from)', 'ERROR:%invalid period%| [1986-12-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_insert(10004, 'Intern', NULL, '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1985-01-01', '1987-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-I4 insert NULL from rejected', 'ERROR:%invalid period%| [1986-12-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1986-12-01', '1995-12-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U1 update full row (exact bounds)', '1 | [1986-12-01,1995-12-01)=Lead', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1986-01-01', '1990-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U2 update cut start', '1 | [1986-12-01,1990-01-01)=Lead; [1990-01-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1990-01-01', '1995-12-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U3 update cut end', '1 | [1986-12-01,1990-01-01)=Engineer; [1990-01-01,1995-12-01)=Lead', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1990-01-01', '1991-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U4 update split middle (3 rows)', '1 | [1986-12-01,1990-01-01)=Engineer; [1990-01-01,1991-01-01)=Lead; [1991-01-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1995-01-01', '1996-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1994-01-01', '1997-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U5 update spanning two rows', '2 | [1986-12-01,1995-01-01)=Engineer; [1995-01-01,1995-12-01)=Lead; [1995-12-01,1996-01-01)=Lead; [1996-01-01,)=Senior Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1997-01-01', '1998-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1996-01-01', '1999-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U6 update open-ended row, bounded period', '1 | [1995-12-01,1997-01-01)=Senior Engineer; [1997-01-01,1998-01-01)=Lead; [1998-01-01,)=Senior Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1997-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1996-01-01', '1999-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U7 update with p_to NULL', '1 | [1995-12-01,1997-01-01)=Senior Engineer; [1997-01-01,)=Lead', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1980-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1980-01-01', '1985-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U8 update touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Engineer', '1990-01-01', '1991-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U9 update same value, no coalescing', '1 | [1986-12-01,1990-01-01)=Engineer; [1990-01-01,1991-01-01)=Engineer; [1991-01-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_update(10004, 'Lead', '1991-01-01', '1990-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-U10 update invalid period rejected', 'ERROR:%invalid period%| [1986-12-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1986-12-01', '1995-12-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D1 delete full row', '1 | (none)', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1986-01-01', '1990-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D2 delete cut start', '1 | [1990-01-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1990-01-01', '1995-12-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D3 delete cut end', '1 | [1986-12-01,1990-01-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1990-01-01', '1991-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1986-01-01', '1995-12-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D4 delete split middle (2 rows)', '1 | [1986-12-01,1990-01-01)=Engineer; [1991-01-01,1995-12-01)=Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1995-01-01', '1996-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1994-01-01', '1997-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D5 delete spanning two rows', '2 | [1986-12-01,1995-01-01)=Engineer; [1996-01-01,)=Senior Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1997-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1996-01-01', '1999-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D6 delete open-ended (p_to NULL)', '1 | [1995-12-01,1997-01-01)=Senior Engineer', :'ret' || ' | ' || :'state');

BEGIN;
SELECT pg_temp.try_sql($$SELECT titles_temporal_delete(10004, '1980-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('titles', 10004, '1980-01-01', '1985-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('T-D7 delete touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');
-- Dept_emp (emp 10010; manager coverage with emp 110344)

BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_insert(10010, 'd005', '1995-01-01', '1996-11-24')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1995-01-01', '1997-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-I1 insert free period before first row', '1 | [1995-01-01,1996-11-24)=d005; [1996-11-24,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_insert(10010, 'd005', '1996-01-01', '1997-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1995-01-01', '1997-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-I2 insert overlapping rejected', 'ERROR:%overlap%| [1996-11-24,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_insert(10010, 'd005', '1995-01-01', '1995-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1995-01-01', '1997-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-I3 insert invalid period (to = from)', 'ERROR:%invalid period%| [1996-11-24,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '1996-11-24', '2000-06-26')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-01-01', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U1 update full row (exact bounds)', '1 | [1996-11-24,2000-06-26)=d005', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '1996-01-01', '1998-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-01-01', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U2 update cut start', '1 | [1996-11-24,1998-01-01)=d005; [1998-01-01,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '1998-01-01', '2000-06-26')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U3 update cut end', '1 | [1996-11-24,1998-01-01)=d004; [1998-01-01,2000-06-26)=d005', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '1998-01-01', '1999-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U4 update split middle (3 rows)', '1 | [1996-11-24,1998-01-01)=d004; [1998-01-01,1999-01-01)=d005; [1999-01-01,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '2000-01-01', '2001-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1999-01-01', '2002-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U5 update spanning two rows', '2 | [1996-11-24,2000-01-01)=d004; [2000-01-01,2000-06-26)=d005; [2000-06-26,2001-01-01)=d005; [2001-01-01,)=d006', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '2002-01-01', '2003-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '2001-01-01', '2004-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U6 update open-ended row, bounded period', '1 | [2000-06-26,2002-01-01)=d006; [2002-01-01,2003-01-01)=d005; [2003-01-01,)=d006', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '2002-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '2001-01-01', '2004-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U7 update with p_to NULL', '1 | [2000-06-26,2002-01-01)=d006; [2002-01-01,)=d005', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '1980-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1980-01-01', '1985-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U8 update touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd004', '1998-01-01', '1999-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U9 update same value, no coalescing', '1 | [1996-11-24,1998-01-01)=d004; [1998-01-01,1999-01-01)=d004; [1999-01-01,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd005', '1999-01-01', '1998-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U10 update invalid period rejected', 'ERROR:%invalid period%| [1996-11-24,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(10010, 'd999', '1998-01-01', '1999-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-U11 update to unknown department keeps original FK error', 'ERROR:%dept_emp_dept_no_fkey%| [1996-11-24,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '1996-11-24', '2000-06-26')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-01-01', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D1 delete full row', '1 | (none)', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '1996-01-01', '1998-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-01-01', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D2 delete cut start', '1 | [1998-01-01,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '1998-01-01', '2000-06-26')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D3 delete cut end', '1 | [1996-11-24,1998-01-01)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '1998-01-01', '1999-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1996-11-24', '2000-06-26') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D4 delete split middle (2 rows)', '1 | [1996-11-24,1998-01-01)=d004; [1999-01-01,2000-06-26)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '2000-01-01', '2001-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1999-01-01', '2002-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D5 delete spanning two rows', '2 | [1996-11-24,2000-01-01)=d004; [2001-01-01,)=d006', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '2002-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '2001-01-01', '2004-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D6 delete open-ended (p_to NULL)', '1 | [2000-06-26,2002-01-01)=d006', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(10010, '1980-01-01', '1985-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 10010, '1980-01-01', '1985-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-D7 delete touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(110344, 'd005', '1990-01-01', '1991-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 110344, '1900-01-01', '2100-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M1 manager: update inside manager period rejected', 'ERROR:%not covered by membership%| [1985-11-22,)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(110344, '1990-01-01', '1991-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 110344, '1900-01-01', '2100-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M2 manager: delete inside manager period rejected', 'ERROR:%not covered by membership%| [1985-11-22,)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(110344, '1992-01-01', NULL)$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 110344, '1900-01-01', '2100-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M3 manager: delete cutting manager period end rejected', 'ERROR:%not covered by membership%| [1985-11-22,)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(110344, 'd005', '1993-01-01', '1994-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 110344, '1900-01-01', '2100-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M4 manager: update outside manager period ok', '1 | [1985-11-22,1993-01-01)=d004; [1993-01-01,1994-01-01)=d005; [1994-01-01,)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_update(110344, 'd004', '1990-01-01', '1991-01-01')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 110344, '1900-01-01', '2100-01-01') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M5 manager: update same dept inside manager period ok', '1 | [1985-11-22,1990-01-01)=d004; [1990-01-01,1991-01-01)=d004; [1991-01-01,)=d004', :'ret' || ' | ' || :'state');
BEGIN;
SELECT pg_temp.try_sql($$SELECT dept_emp_temporal_delete(110344, '1980-01-01', '1985-11-22')$$) AS ret \gset
SELECT pg_temp.hist('dept_emp', 110344, '1980-01-01', '1985-11-22') AS state \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M6 manager: delete touching nothing returns 0', '0 | (none)', :'ret' || ' | ' || :'state');

-- SQLSTATE of a rejected manager-coverage change stays 23503 (foreign_key_violation)
CREATE FUNCTION pg_temp.sqlstate_of(p_sql text) RETURNS text LANGUAGE plpgsql AS $f$
BEGIN
    EXECUTE p_sql;
    RETURN 'no error';
EXCEPTION WHEN OTHERS THEN
    RETURN SQLSTATE;
END $f$;

BEGIN;
SELECT pg_temp.sqlstate_of($$SELECT dept_emp_temporal_update(110344, 'd005', '1990-01-01', '1991-01-01')$$) AS ret \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M7 manager: rejected update has SQLSTATE 23503', '23503', :'ret');

BEGIN;
SELECT pg_temp.sqlstate_of($$SELECT dept_emp_temporal_delete(110344, '1990-01-01', '1991-01-01')$$) AS ret \gset
ROLLBACK;
INSERT INTO test_result (kasus, harapan, hasil) VALUES ('D-M8 manager: rejected delete has SQLSTATE 23503', '23503', :'ret');

SELECT no, kasus, harapan, hasil, coalesce(hasil LIKE harapan, false) AS lulus FROM test_result ORDER BY no;

DO $$
DECLARE v_fail integer;
BEGIN
    SELECT count(*) INTO v_fail FROM test_result WHERE NOT coalesce(hasil LIKE harapan, false);
    IF v_fail > 0 THEN
        RAISE EXCEPTION '% test case(s) failed', v_fail;
    END IF;
END $$;
