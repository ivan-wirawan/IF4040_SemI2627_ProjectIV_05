-- Sample queries for projection, selection, union and set difference (laporan 3.2.6-3.2.9).
-- Run: psql -X -d <db> -f samples/temporal_algebra_1.sql   (after sql/01, 02 and 05 to 08)
-- Read-only: only creates temp views, which disappear when the session ends.
\set ON_ERROR_STOP on
\pset pager off
\encoding UTF8
SET search_path = employees_temporal, public;
CREATE OR REPLACE TEMP VIEW member_d004 AS
    SELECT emp_no, valid_period FROM dept_emp WHERE dept_no = 'd004';
CREATE OR REPLACE TEMP VIEW senior_engineer AS
    SELECT emp_no, valid_period FROM titles WHERE title = 'Senior Engineer';
CREATE OR REPLACE TEMP VIEW manager_d004 AS
    SELECT emp_no, valid_period FROM dept_manager WHERE dept_no = 'd004';
\set ECHO queries

\echo '=== 1. PROJECTION: kapan d004 memiliki manajer? ==='
SELECT * FROM temporal_projection('dept_manager', ARRAY['dept_no'])
     AS t(dept_no varchar, valid_period daterange)
WHERE dept_no = 'd004' ORDER BY valid_period;

\echo '=== 2. SELECTION: siapa yang pernah bergaji di atas 155.000? ==='
SELECT * FROM temporal_selection('salaries', 'salary > 155000')
     AS t(emp_no int, salary int, valid_period daterange)
ORDER BY salary DESC;

\echo '=== 2b. SELECTION + syarat waktu: yang berlaku pada 2002-01-01 ==='
SELECT * FROM temporal_selection('salaries', 'salary > 155000')
     AS t(emp_no int, salary int, valid_period daterange)
WHERE valid_period @> DATE '2002-01-01' ORDER BY salary DESC;

\echo '=== 3. UNION: kapan menjadi anggota d004 ATAU Senior Engineer? ==='
SELECT * FROM temporal_union('member_d004', 'senior_engineer')
     AS t(emp_no int, valid_period daterange)
WHERE emp_no IN (10018, 10029) ORDER BY emp_no, valid_period;

\echo '=== 4. DIFFERENCE: masa jabatan manajer d004 ==='
SELECT * FROM manager_d004 ORDER BY valid_period;
\echo '=== Keanggotaan d004 dikurangi masa jabatan ==='
SELECT * FROM temporal_difference('member_d004', 'manager_d004')
     AS t(emp_no int, valid_period daterange)
WHERE emp_no IN (SELECT emp_no FROM manager_d004) ORDER BY emp_no, valid_period;
