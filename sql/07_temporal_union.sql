-- Temporal union, plus the union-compatibility check also used by 08.
-- Needs 05_temporal_projection.sql (shared helpers and conventions).
-- union = {z | z IN r1 OR z IN r2}
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = employees_temporal, public;

-- Union-compatible: same number of attributes, same types by position (names may differ).
CREATE OR REPLACE FUNCTION employees_temporal.temporal_check_compatible(p_r1 regclass, p_r2 regclass)
RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    a record;
    b record;
BEGIN
    SELECT * INTO a FROM temporal_attributes(p_r1);
    SELECT * INTO b FROM temporal_attributes(p_r2);
    IF a.types <> b.types THEN
        RAISE EXCEPTION 'relations % and % are not union-compatible', p_r1, p_r2
            USING DETAIL = format('%s has (%s), %s has (%s).',
                p_r1, (SELECT string_agg(n || ' ' || t::regtype, ', ' ORDER BY i) FROM unnest(a.names, a.types) WITH ORDINALITY AS u(n, t, i)),
                p_r2, (SELECT string_agg(n || ' ' || t::regtype, ', ' ORDER BY i) FROM unnest(b.names, b.types) WITH ORDINALITY AS u(n, t, i))),
            HINT = 'Project both relations to the same attributes first.';
    END IF;
END
$fn$;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_union(p_r1 regclass, p_r2 regclass)
RETURNS SETOF record
LANGUAGE plpgsql STABLE
SET search_path = employees_temporal, public
AS $fn$
BEGIN
    PERFORM temporal_check_compatible(p_r1, p_r2);
    -- UNION (not UNION ALL) removes rows with equal attributes and equal period.
    RETURN QUERY EXECUTE format(
        'SELECT %s, valid_period FROM %s WHERE NOT isempty(valid_period)
         UNION
         SELECT %s, valid_period FROM %s WHERE NOT isempty(valid_period)',
        temporal_column_list((temporal_attributes(p_r1)).names), p_r1,
        temporal_column_list((temporal_attributes(p_r2)).names), p_r2);
END
$fn$;

COMMENT ON FUNCTION employees_temporal.temporal_check_compatible(regclass, regclass) IS 'Raise an error unless both relations have the same attribute types by position';
COMMENT ON FUNCTION employees_temporal.temporal_union(regclass, regclass) IS 'Temporal union of two union-compatible relations; duplicates removed, not coalesced';

COMMIT;
