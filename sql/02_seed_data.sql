-- Run from repository root using psql, after preprocessing.py and 01_schema.sql.
-- \copy reads LOCAL CSV files without superuser/server-filesystem permissions.
-- Requires an empty schema. Repeated import fails before changing existing data.
\set ON_ERROR_STOP on
\timing on
BEGIN;
SET LOCAL search_path = employees_temporal, public;
SET LOCAL datestyle = 'ISO, YMD';
SET LOCAL client_encoding = 'UTF8';
-- Serialize seed attempts and reject accidental import into an occupied database.
LOCK TABLE employees, departments, dept_emp, salaries, titles, dept_manager IN EXCLUSIVE MODE;
DO $$ BEGIN
    IF EXISTS (SELECT 1 FROM employees) OR EXISTS (SELECT 1 FROM departments)
       OR EXISTS (SELECT 1 FROM dept_emp) OR EXISTS (SELECT 1 FROM salaries)
       OR EXISTS (SELECT 1 FROM titles) OR EXISTS (SELECT 1 FROM dept_manager) THEN
        RAISE EXCEPTION 'Seed requires empty tables; use a fresh database for re-import';
    END IF;
END $$;
\copy employees (emp_no,birth_date,first_name,last_name,gender,hire_date) FROM 'data/employees.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy departments (dept_no,dept_name) FROM 'data/departments.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy dept_emp (emp_no,dept_no,from_date,to_date) FROM 'data/dept_emp.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy salaries (emp_no,salary,from_date,to_date) FROM 'data/salaries_1.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy salaries (emp_no,salary,from_date,to_date) FROM 'data/salaries_2.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy salaries (emp_no,salary,from_date,to_date) FROM 'data/salaries_3.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy titles (emp_no,title,from_date,to_date) FROM 'data/titles.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
\copy dept_manager (emp_no,dept_no,from_date,to_date) FROM 'data/dept_manager.csv' WITH (FORMAT csv, HEADER true, NULL '', ENCODING 'UTF8')
COMMIT;
ANALYZE employees_temporal.employees;
ANALYZE employees_temporal.departments;
ANALYZE employees_temporal.dept_emp;
ANALYZE employees_temporal.salaries;
ANALYZE employees_temporal.titles;
ANALYZE employees_temporal.dept_manager;
SELECT 'employees' AS table_name, count(*) AS rows FROM employees_temporal.employees
UNION ALL SELECT 'departments', count(*) FROM employees_temporal.departments
UNION ALL SELECT 'dept_emp', count(*) FROM employees_temporal.dept_emp
UNION ALL SELECT 'salaries', count(*) FROM employees_temporal.salaries
UNION ALL SELECT 'titles', count(*) FROM employees_temporal.titles
UNION ALL SELECT 'dept_manager', count(*) FROM employees_temporal.dept_manager
ORDER BY table_name;
