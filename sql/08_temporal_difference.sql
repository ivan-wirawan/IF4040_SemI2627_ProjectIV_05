-- Temporal set difference. Needs 05_temporal_projection.sql and 07_temporal_union.sql.
-- difference = one row per maximal period of x[V] minus the periods of all value-equivalent
--              rows of r2, for every x IN r1
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL search_path = employees_temporal, public;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_difference(p_r1 regclass, p_r2 regclass)
RETURNS SETOF record
LANGUAGE plpgsql STABLE
SET search_path = employees_temporal, public
AS $fn$
DECLARE
    v_cols text := temporal_column_list((temporal_attributes(p_r1)).names);
BEGIN
    PERFORM temporal_check_compatible(p_r1, p_r2);
    -- removed = all periods of the value-equivalent rows of r2 as one datemultirange.
    -- PARTITION BY treats NULL attributes as equal and needs only one sort, no self join.
    RETURN QUERY EXECUTE format(
        'SELECT DISTINCT %1$s, piece
         FROM (SELECT *, range_agg("?valid") FILTER (WHERE "?src" = 2) OVER (PARTITION BY %1$s) AS "?removed"
               FROM (SELECT %1$s, valid_period AS "?valid", 1 AS "?src" FROM %2$s WHERE NOT isempty(valid_period)
                     UNION ALL
                     SELECT %3$s, valid_period, 2 FROM %4$s WHERE NOT isempty(valid_period)) AS both_rel
              ) AS r
         CROSS JOIN LATERAL unnest(datemultirange("?valid") - coalesce("?removed", ''{}'')) AS piece
         WHERE "?src" = 1',
        v_cols, p_r1, temporal_column_list((temporal_attributes(p_r2)).names), p_r2);
END
$fn$;

COMMENT ON FUNCTION employees_temporal.temporal_difference(regclass, regclass) IS 'Rows of r1 with the time of value-equivalent rows of r2 cut out; one r1 row can give 0, 1 or more rows';

COMMIT;
