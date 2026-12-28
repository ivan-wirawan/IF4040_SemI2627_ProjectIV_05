-- No SET search_path, because it would prevent inlining and index use
\set ON_ERROR_STOP on
BEGIN;

CREATE OR REPLACE FUNCTION employees_temporal.salaries_timeslice(p_at date)
RETURNS TABLE (emp_no integer, salary integer)
LANGUAGE sql STABLE
AS $$
    SELECT s.emp_no, s.salary
    FROM employees_temporal.salaries s
    WHERE s.valid_period @> p_at
$$;

CREATE OR REPLACE FUNCTION employees_temporal.titles_timeslice(p_at date)
RETURNS TABLE (emp_no integer, title varchar)
LANGUAGE sql STABLE
AS $$
    SELECT t.emp_no, t.title
    FROM employees_temporal.titles t
    WHERE t.valid_period @> p_at
$$;

CREATE OR REPLACE FUNCTION employees_temporal.dept_emp_timeslice(p_at date)
RETURNS TABLE (emp_no integer, dept_no varchar)
LANGUAGE sql STABLE
AS $$
    SELECT d.emp_no, d.dept_no
    FROM employees_temporal.dept_emp d
    WHERE d.valid_period @> p_at
$$;

CREATE OR REPLACE FUNCTION employees_temporal.dept_manager_timeslice(p_at date)
RETURNS TABLE (emp_no integer, dept_no varchar)
LANGUAGE sql STABLE
AS $$
    SELECT m.emp_no, m.dept_no
    FROM employees_temporal.dept_manager m
    WHERE m.valid_period @> p_at
$$;

CREATE OR REPLACE FUNCTION employees_temporal.employee_timeslice(p_at date)
RETURNS TABLE (
    emp_no integer, first_name varchar, last_name varchar,
    dept_no varchar, dept_name varchar, title varchar, salary integer, is_manager boolean)
LANGUAGE sql STABLE
AS $$
    SELECT e.emp_no, e.first_name, e.last_name,
           de.dept_no, d.dept_name, t.title, s.salary, m.emp_no IS NOT NULL
    FROM employees_temporal.employees e
    JOIN employees_temporal.dept_emp de
      ON de.emp_no = e.emp_no AND de.valid_period @> p_at
    JOIN employees_temporal.departments d ON d.dept_no = de.dept_no
    LEFT JOIN employees_temporal.titles t
      ON t.emp_no = e.emp_no AND t.valid_period @> p_at
    LEFT JOIN employees_temporal.salaries s
      ON s.emp_no = e.emp_no AND s.valid_period @> p_at
    LEFT JOIN employees_temporal.dept_manager m
      ON m.emp_no = e.emp_no AND m.dept_no = de.dept_no AND m.valid_period @> p_at
$$;

COMMENT ON FUNCTION employees_temporal.salaries_timeslice(date) IS 'Salaries valid at p_at';
COMMENT ON FUNCTION employees_temporal.titles_timeslice(date) IS 'Titles valid at p_at';
COMMENT ON FUNCTION employees_temporal.dept_emp_timeslice(date) IS 'Department memberships valid at p_at';
COMMENT ON FUNCTION employees_temporal.dept_manager_timeslice(date) IS 'Department managers valid at p_at';
COMMENT ON FUNCTION employees_temporal.employee_timeslice(date) IS 'Combined state of each employee at p_at';

COMMIT;
