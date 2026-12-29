-- Temporal selection. Needs 05_temporal_projection.sql (shared helpers and conventions).
-- selection = {z | z IN r AND P(z[A])}
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = employees_temporal, public;

-- p_predicate is SQL text over the non-timestamp attributes, e.g. 'salary > 100000'. It is run
-- with the caller's privileges; never build it from untrusted input.
CREATE OR REPLACE FUNCTION employees_temporal.temporal_selection(p_rel regclass, p_predicate text)
RETURNS SETOF record
LANGUAGE plpgsql STABLE
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_cols text := temporal_column_list((temporal_attributes(p_rel)).names);
BEGIN
    IF p_predicate IS NULL OR btrim(p_predicate) = '' THEN
        RAISE EXCEPTION 'temporal selection needs a predicate';
    END IF;
    -- The inner query hides the timestamp under another name, so P can only see z[A].
    RETURN QUERY EXECUTE format(
        'SELECT DISTINCT %1$s, "?valid" FROM (SELECT %1$s, valid_period AS "?valid" FROM %2$s) AS r
         WHERE NOT isempty("?valid") AND (%3$s
         )', v_cols, p_rel, p_predicate);
END
$fn$;

COMMENT ON FUNCTION employees_temporal.temporal_selection(regclass, text) IS 'Rows whose non-timestamp attributes satisfy the predicate (trusted SQL text); valid_period unchanged';

COMMIT;
