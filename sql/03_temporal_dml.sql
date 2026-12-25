-- Temporal DML (insert/update/delete over a valid-time period)
-- Run with psql after 01_schema.sql and 02_seed_data.sql; safe to re-run (CREATE OR REPLACE).
--
-- Semantics (half-open periods [from,to), NULL to = unbounded):
--   insert: rejected if the period overlaps an existing row of the same employee; returns 1.
--   update: only existing facts are changed (no gap filling). Rows overlapping the period are
--           split into left remnant (old value), middle (new value), right remnant (old value).
--   delete: same split, but the middle part is dropped.
--   update/delete return the number of existing rows that overlapped the period (0 = no-op).
--   Adjacent rows with equal values are NOT coalesced.
-- Update/delete are one data-modifying statement so the PERIOD FK from dept_manager is only
-- checked on the final state (two statements would fail it). valid_period is generated and
-- never written directly.
-- dept_emp update/delete that would leave a dept_manager period without membership coverage in the
-- managed department fail with SQLSTATE 23503 and a readable message (the FK decides, not us).
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = employees_temporal, public;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_period(p_from date, p_to date)
RETURNS daterange
LANGUAGE plpgsql
IMMUTABLE
SET search_path = employees_temporal, public
AS $fn$
BEGIN
    IF p_from IS NULL OR NOT isfinite(p_from) THEN
        RAISE EXCEPTION 'invalid period: from date must be a finite date (got %)', p_from;
    END IF;
    IF p_to IS NOT NULL AND NOT isfinite(p_to) THEN
        RAISE EXCEPTION 'invalid period: to date must be finite or NULL (got %)', p_to;
    END IF;
    IF p_to IS NOT NULL AND p_to <= p_from THEN
        RAISE EXCEPTION 'invalid period: to date % must be after from date %', p_to, p_from;
    END IF;
    RETURN daterange(p_from, p_to, '[)');
END
$fn$;
COMMENT ON FUNCTION employees_temporal.temporal_period(date, date) IS 'Validate dates and return the half-open daterange [p_from,p_to); NULL p_to = unbounded';

CREATE OR REPLACE FUNCTION employees_temporal.salaries_temporal_insert(
    p_emp_no integer, p_salary integer, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_ex_period daterange;
    v_ex_value text;
BEGIN
    SELECT t.valid_period, t.salary::text INTO v_ex_period, v_ex_value
    FROM salaries t
    WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
    ORDER BY t.from_date
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'emp_no %: requested period % overlaps existing period % (salary = %)',
            p_emp_no, v_period, v_ex_period, v_ex_value;
    END IF;

    INSERT INTO salaries (emp_no, salary, from_date, to_date)
    VALUES (p_emp_no, p_salary, p_from, p_to);
    RETURN 1;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.salaries_temporal_update(
    p_emp_no integer, p_salary integer, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_count integer;
BEGIN
    -- One statement: delete overlapped rows and insert left remnant, new middle, right remnant.
    WITH old AS (
        DELETE FROM salaries t
        WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
        RETURNING t.emp_no, t.salary, t.from_date, t.to_date
    ),
    pieces AS (
        SELECT o.emp_no, o.salary, o.from_date, p_from AS to_date
        FROM old o WHERE o.from_date < p_from
        UNION ALL
        SELECT o.emp_no, p_salary, greatest(o.from_date, p_from), least(o.to_date, p_to)
        FROM old o
        UNION ALL
        SELECT o.emp_no, o.salary, p_to, o.to_date
        FROM old o WHERE p_to IS NOT NULL AND (o.to_date IS NULL OR o.to_date > p_to)
    ),
    ins AS (
        INSERT INTO salaries (emp_no, salary, from_date, to_date)
        SELECT emp_no, salary, from_date, to_date FROM pieces
        RETURNING 1
    )
    SELECT count(*) INTO v_count FROM old;
    RETURN v_count;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.salaries_temporal_delete(
    p_emp_no integer, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_count integer;
BEGIN
    -- One statement: delete overlapped rows and re-insert only the remnants outside the period.
    WITH old AS (
        DELETE FROM salaries t
        WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
        RETURNING t.emp_no, t.salary, t.from_date, t.to_date
    ),
    pieces AS (
        SELECT o.emp_no, o.salary, o.from_date, p_from AS to_date
        FROM old o WHERE o.from_date < p_from
        UNION ALL
        SELECT o.emp_no, o.salary, p_to, o.to_date
        FROM old o WHERE p_to IS NOT NULL AND (o.to_date IS NULL OR o.to_date > p_to)
    ),
    ins AS (
        INSERT INTO salaries (emp_no, salary, from_date, to_date)
        SELECT emp_no, salary, from_date, to_date FROM pieces
        RETURNING 1
    )
    SELECT count(*) INTO v_count FROM old;
    RETURN v_count;
END
$fn$;

COMMENT ON FUNCTION employees_temporal.salaries_temporal_insert(integer, integer, date, date) IS 'Insert a salaries row for [p_from,p_to); rejects overlap with existing history; returns 1';
COMMENT ON FUNCTION employees_temporal.salaries_temporal_update(integer, integer, date, date) IS 'Set salary over [p_from,p_to) on existing rows, splitting at the bounds; returns number of rows touched';
COMMENT ON FUNCTION employees_temporal.salaries_temporal_delete(integer, date, date) IS 'Remove [p_from,p_to) from existing salaries rows, keeping remnants; returns number of rows touched';

CREATE OR REPLACE FUNCTION employees_temporal.titles_temporal_insert(
    p_emp_no integer, p_title varchar, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_ex_period daterange;
    v_ex_value text;
BEGIN
    SELECT t.valid_period, t.title::text INTO v_ex_period, v_ex_value
    FROM titles t
    WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
    ORDER BY t.from_date
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'emp_no %: requested period % overlaps existing period % (title = %)',
            p_emp_no, v_period, v_ex_period, v_ex_value;
    END IF;

    INSERT INTO titles (emp_no, title, from_date, to_date)
    VALUES (p_emp_no, p_title, p_from, p_to);
    RETURN 1;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.titles_temporal_update(
    p_emp_no integer, p_title varchar, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_count integer;
BEGIN
    -- One statement: delete overlapped rows and insert left remnant, new middle, right remnant.
    WITH old AS (
        DELETE FROM titles t
        WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
        RETURNING t.emp_no, t.title, t.from_date, t.to_date
    ),
    pieces AS (
        SELECT o.emp_no, o.title, o.from_date, p_from AS to_date
        FROM old o WHERE o.from_date < p_from
        UNION ALL
        SELECT o.emp_no, p_title, greatest(o.from_date, p_from), least(o.to_date, p_to)
        FROM old o
        UNION ALL
        SELECT o.emp_no, o.title, p_to, o.to_date
        FROM old o WHERE p_to IS NOT NULL AND (o.to_date IS NULL OR o.to_date > p_to)
    ),
    ins AS (
        INSERT INTO titles (emp_no, title, from_date, to_date)
        SELECT emp_no, title, from_date, to_date FROM pieces
        RETURNING 1
    )
    SELECT count(*) INTO v_count FROM old;
    RETURN v_count;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.titles_temporal_delete(
    p_emp_no integer, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_count integer;
BEGIN
    -- One statement: delete overlapped rows and re-insert only the remnants outside the period.
    WITH old AS (
        DELETE FROM titles t
        WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
        RETURNING t.emp_no, t.title, t.from_date, t.to_date
    ),
    pieces AS (
        SELECT o.emp_no, o.title, o.from_date, p_from AS to_date
        FROM old o WHERE o.from_date < p_from
        UNION ALL
        SELECT o.emp_no, o.title, p_to, o.to_date
        FROM old o WHERE p_to IS NOT NULL AND (o.to_date IS NULL OR o.to_date > p_to)
    ),
    ins AS (
        INSERT INTO titles (emp_no, title, from_date, to_date)
        SELECT emp_no, title, from_date, to_date FROM pieces
        RETURNING 1
    )
    SELECT count(*) INTO v_count FROM old;
    RETURN v_count;
END
$fn$;

COMMENT ON FUNCTION employees_temporal.titles_temporal_insert(integer, varchar, date, date) IS 'Insert a titles row for [p_from,p_to); rejects overlap with existing history; returns 1';
COMMENT ON FUNCTION employees_temporal.titles_temporal_update(integer, varchar, date, date) IS 'Set title over [p_from,p_to) on existing rows, splitting at the bounds; returns number of rows touched';
COMMENT ON FUNCTION employees_temporal.titles_temporal_delete(integer, date, date) IS 'Remove [p_from,p_to) from existing titles rows, keeping remnants; returns number of rows touched';

CREATE OR REPLACE FUNCTION employees_temporal.dept_emp_temporal_insert(
    p_emp_no integer, p_dept_no varchar, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_ex_period daterange;
    v_ex_value text;
BEGIN
    SELECT t.valid_period, t.dept_no::text INTO v_ex_period, v_ex_value
    FROM dept_emp t
    WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
    ORDER BY t.from_date
    LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION 'emp_no %: requested period % overlaps existing period % (dept_no = %)',
            p_emp_no, v_period, v_ex_period, v_ex_value;
    END IF;

    INSERT INTO dept_emp (emp_no, dept_no, from_date, to_date)
    VALUES (p_emp_no, p_dept_no, p_from, p_to);
    RETURN 1;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.dept_emp_temporal_update(
    p_emp_no integer, p_dept_no varchar, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_count integer;
    v_mgr text;
    v_constraint text;
BEGIN
    BEGIN
        -- One statement: delete overlapped rows and insert left remnant, new middle, right remnant.
        WITH old AS (
            DELETE FROM dept_emp t
            WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
            RETURNING t.emp_no, t.dept_no, t.from_date, t.to_date
        ),
        pieces AS (
            SELECT o.emp_no, o.dept_no, o.from_date, p_from AS to_date
            FROM old o WHERE o.from_date < p_from
            UNION ALL
            SELECT o.emp_no, p_dept_no, greatest(o.from_date, p_from), least(o.to_date, p_to)
            FROM old o
            UNION ALL
            SELECT o.emp_no, o.dept_no, p_to, o.to_date
            FROM old o WHERE p_to IS NOT NULL AND (o.to_date IS NULL OR o.to_date > p_to)
        ),
        ins AS (
            INSERT INTO dept_emp (emp_no, dept_no, from_date, to_date)
            SELECT emp_no, dept_no, from_date, to_date FROM pieces
            RETURNING 1
        )
        SELECT count(*) INTO v_count FROM old;
    EXCEPTION WHEN foreign_key_violation THEN
        -- Only the manager PERIOD FK gets a rewritten message; other FK errors pass through.
        GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
        IF v_constraint IS DISTINCT FROM 'dept_manager_membership_fk' THEN
            RAISE;
        END IF;
        SELECT string_agg(m.dept_no::text || ' ' || m.valid_period::text, ', ' ORDER BY m.from_date) INTO v_mgr
        FROM dept_manager m WHERE m.emp_no = p_emp_no AND m.valid_period && v_period;
        RAISE EXCEPTION 'emp_no %: changing dept_emp over % would leave a dept_manager period not covered by membership in the managed department',
            p_emp_no, v_period
            USING ERRCODE = 'foreign_key_violation',
                  DETAIL = format('dept_manager rows overlapping the period: %s', coalesce(v_mgr, '(none)')),
                  HINT = 'Change the dept_manager period first, then change dept_emp.';
    END;
    RETURN v_count;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.dept_emp_temporal_delete(
    p_emp_no integer, p_from date, p_to date)
RETURNS integer
LANGUAGE plpgsql
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_period daterange := temporal_period(p_from, p_to);
    v_count integer;
    v_mgr text;
    v_constraint text;
BEGIN
    BEGIN
        -- One statement: delete overlapped rows and re-insert only the remnants outside the period.
        WITH old AS (
            DELETE FROM dept_emp t
            WHERE t.emp_no = p_emp_no AND t.valid_period && v_period
            RETURNING t.emp_no, t.dept_no, t.from_date, t.to_date
        ),
        pieces AS (
            SELECT o.emp_no, o.dept_no, o.from_date, p_from AS to_date
            FROM old o WHERE o.from_date < p_from
            UNION ALL
            SELECT o.emp_no, o.dept_no, p_to, o.to_date
            FROM old o WHERE p_to IS NOT NULL AND (o.to_date IS NULL OR o.to_date > p_to)
        ),
        ins AS (
            INSERT INTO dept_emp (emp_no, dept_no, from_date, to_date)
            SELECT emp_no, dept_no, from_date, to_date FROM pieces
            RETURNING 1
        )
        SELECT count(*) INTO v_count FROM old;
    EXCEPTION WHEN foreign_key_violation THEN
        -- Only the manager PERIOD FK gets a rewritten message; other FK errors pass through.
        GET STACKED DIAGNOSTICS v_constraint = CONSTRAINT_NAME;
        IF v_constraint IS DISTINCT FROM 'dept_manager_membership_fk' THEN
            RAISE;
        END IF;
        SELECT string_agg(m.dept_no::text || ' ' || m.valid_period::text, ', ' ORDER BY m.from_date) INTO v_mgr
        FROM dept_manager m WHERE m.emp_no = p_emp_no AND m.valid_period && v_period;
        RAISE EXCEPTION 'emp_no %: changing dept_emp over % would leave a dept_manager period not covered by membership in the managed department',
            p_emp_no, v_period
            USING ERRCODE = 'foreign_key_violation',
                  DETAIL = format('dept_manager rows overlapping the period: %s', coalesce(v_mgr, '(none)')),
                  HINT = 'Change the dept_manager period first, then change dept_emp.';
    END;
    RETURN v_count;
END
$fn$;

COMMENT ON FUNCTION employees_temporal.dept_emp_temporal_insert(integer, varchar, date, date) IS 'Insert a dept_emp row for [p_from,p_to); rejects overlap with existing history; returns 1';
COMMENT ON FUNCTION employees_temporal.dept_emp_temporal_update(integer, varchar, date, date) IS 'Set dept_no over [p_from,p_to) on existing rows, splitting at the bounds; rejected (23503) if a dept_manager period would lose membership coverage; returns number of rows touched';
COMMENT ON FUNCTION employees_temporal.dept_emp_temporal_delete(integer, date, date) IS 'Remove [p_from,p_to) from existing dept_emp rows, keeping remnants; rejected (23503) if a dept_manager period would lose membership coverage; returns number of rows touched';

COMMIT;
