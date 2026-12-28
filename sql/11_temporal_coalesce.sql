\set ON_ERROR_STOP on
BEGIN;

CREATE OR REPLACE FUNCTION employees_temporal.temporal_coalesce(p_query text)
RETURNS TABLE (data jsonb, valid_period daterange)
LANGUAGE plpgsql STABLE STRICT
SET search_path = employees_temporal, public
AS $fn$
BEGIN
    RETURN QUERY EXECUTE format(
        $q$
        SELECT g.data, u.period
        FROM (
            SELECT to_jsonb(q) - ARRAY['valid_period', 'from_date', 'to_date'] AS data,
                   range_agg(q.valid_period) AS periods
            FROM (%s) AS q
            GROUP BY 1
        ) AS g
        CROSS JOIN LATERAL unnest(g.periods) AS u(period)
        ORDER BY g.data, u.period
        $q$, p_query);
END
$fn$;

COMMENT ON FUNCTION employees_temporal.temporal_coalesce(text) IS
'Merge overlapping or adjacent valid_period values of value-equivalent rows returned by p_query';

COMMIT;
