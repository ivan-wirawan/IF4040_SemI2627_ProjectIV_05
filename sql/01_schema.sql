-- Anggota 1 | Employees valid-time database | PostgreSQL 18+
-- Run using psql; create/select a dedicated database before running this file.
-- Deliberately no DROP DATABASE, DROP SCHEMA or CASCADE.
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
    IF current_setting('server_version_num')::integer < 180000 THEN
        RAISE EXCEPTION 'PostgreSQL 18+ required: WITHOUT OVERLAPS and PERIOD foreign key';
    END IF;
END $$;
CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE SCHEMA employees_temporal;
SET LOCAL search_path = employees_temporal, public;

CREATE TABLE employees (
    emp_no integer PRIMARY KEY CHECK (emp_no > 0),
    birth_date date NOT NULL CHECK (isfinite(birth_date)),
    first_name varchar(14) NOT NULL CHECK (btrim(first_name) <> ''),
    last_name varchar(16) NOT NULL CHECK (btrim(last_name) <> ''),
    gender char(1) NOT NULL CHECK (gender IN ('M', 'F')),
    hire_date date NOT NULL CHECK (isfinite(hire_date)),
    CONSTRAINT employees_birth_before_hire CHECK (birth_date < hire_date)
);

CREATE TABLE departments (
    dept_no varchar(4) PRIMARY KEY CHECK (dept_no ~ '^d[0-9]{3}$'),
    dept_name varchar(40) NOT NULL UNIQUE CHECK (btrim(dept_name) <> '')
);

CREATE TABLE dept_emp (
    emp_no integer NOT NULL REFERENCES employees(emp_no),
    dept_no varchar(4) NOT NULL REFERENCES departments(dept_no),
    from_date date NOT NULL,
    to_date date,
    valid_period daterange GENERATED ALWAYS AS (daterange(from_date, to_date, '[)')) STORED NOT NULL,
    PRIMARY KEY (emp_no, from_date),
    CONSTRAINT dept_emp_dates CHECK (
        isfinite(from_date) AND from_date <> DATE '9999-01-01'
        AND (to_date IS NULL OR (isfinite(to_date) AND to_date > from_date AND to_date <> DATE '9999-01-01'))
    ),
    -- One department per employee at a given valid-time point.
    CONSTRAINT dept_emp_employee_no_overlap UNIQUE (emp_no, valid_period WITHOUT OVERLAPS),
    -- Required referenced temporal key for dept_manager's PERIOD FK.
    CONSTRAINT dept_emp_membership_key UNIQUE (emp_no, dept_no, valid_period WITHOUT OVERLAPS)
);

CREATE TABLE salaries (
    emp_no integer NOT NULL REFERENCES employees(emp_no),
    salary integer NOT NULL CHECK (salary > 0),
    from_date date NOT NULL,
    to_date date,
    valid_period daterange GENERATED ALWAYS AS (daterange(from_date, to_date, '[)')) STORED NOT NULL,
    PRIMARY KEY (emp_no, from_date),
    CONSTRAINT salaries_dates CHECK (
        isfinite(from_date) AND from_date <> DATE '9999-01-01'
        AND (to_date IS NULL OR (isfinite(to_date) AND to_date > from_date AND to_date <> DATE '9999-01-01'))
    ),
    CONSTRAINT salaries_employee_no_overlap UNIQUE (emp_no, valid_period WITHOUT OVERLAPS)
);

CREATE TABLE titles (
    emp_no integer NOT NULL REFERENCES employees(emp_no),
    title varchar(50) NOT NULL CHECK (btrim(title) <> ''),
    from_date date NOT NULL,
    to_date date,
    valid_period daterange GENERATED ALWAYS AS (daterange(from_date, to_date, '[)')) STORED NOT NULL,
    PRIMARY KEY (emp_no, from_date),
    CONSTRAINT titles_dates CHECK (
        isfinite(from_date) AND from_date <> DATE '9999-01-01'
        AND (to_date IS NULL OR (isfinite(to_date) AND to_date > from_date AND to_date <> DATE '9999-01-01'))
    ),
    CONSTRAINT titles_employee_no_overlap UNIQUE (emp_no, valid_period WITHOUT OVERLAPS)
);

CREATE TABLE dept_manager (
    emp_no integer NOT NULL REFERENCES employees(emp_no),
    dept_no varchar(4) NOT NULL REFERENCES departments(dept_no),
    from_date date NOT NULL,
    to_date date,
    valid_period daterange GENERATED ALWAYS AS (daterange(from_date, to_date, '[)')) STORED NOT NULL,
    PRIMARY KEY (emp_no, dept_no, from_date),
    CONSTRAINT dept_manager_dates CHECK (
        isfinite(from_date) AND from_date <> DATE '9999-01-01'
        AND (to_date IS NULL OR (isfinite(to_date) AND to_date > from_date AND to_date <> DATE '9999-01-01'))
    ),
    CONSTRAINT dept_manager_department_no_overlap UNIQUE (dept_no, valid_period WITHOUT OVERLAPS),
    CONSTRAINT dept_manager_employee_no_overlap UNIQUE (emp_no, valid_period WITHOUT OVERLAPS),
    -- Manager must be assigned to this department for the WHOLE manager interval.
    -- Multiple adjacent referenced membership intervals may jointly cover it.
    CONSTRAINT dept_manager_membership_fk
        FOREIGN KEY (emp_no, dept_no, PERIOD valid_period)
        REFERENCES dept_emp (emp_no, dept_no, PERIOD valid_period)
);

-- PKs already index employee history by (emp_no, from_date).
-- WITHOUT OVERLAPS already creates GiST indexes; do not duplicate those indexes.
CREATE INDEX dept_emp_department_time_idx ON dept_emp USING gist (dept_no, valid_period);
-- Fast lookup of records that are open in the source snapshot; not 'active today'.
CREATE INDEX salaries_open_idx ON salaries (emp_no) INCLUDE (salary, from_date) WHERE to_date IS NULL;

COMMENT ON SCHEMA employees_temporal IS 'Employees synthetic dataset; one-dimensional valid time; PostgreSQL 18+';
COMMENT ON TABLE employees IS 'Non-versioned identity attributes; birth_date/hire_date are event dates, not row validity';
COMMENT ON TABLE departments IS 'Non-versioned department dictionary';
COMMENT ON COLUMN dept_emp.valid_period IS 'Half-open validity [from_date,to_date); NULL upper means unbounded, not unknown';
COMMENT ON COLUMN salaries.salary IS 'Positive integer amount retained from source; no currency or pay frequency inferred';
COMMENT ON COLUMN salaries.valid_period IS 'One salary per employee at a valid date; generated, never inserted directly';
COMMENT ON COLUMN titles.valid_period IS 'One title per employee at a valid date; generated from date endpoints';
COMMENT ON TABLE dept_manager IS 'Manager validity must be fully covered by matching dept_emp membership';
COMMIT;
